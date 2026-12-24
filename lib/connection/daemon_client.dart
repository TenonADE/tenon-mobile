import 'dart:async';
import 'dart:math';

import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'dial.dart';

enum ConnectionStatus {
  connecting,
  open,

  /// 断线后正在自动重连。
  reconnecting,

  /// 电脑不再信任这台手机，要重新配对。
  untrusted,

  /// 协议版本不兼容，要升级其中一端。
  incompatible,
}

/// 请求发出前或等待结果时连接断开。写操作可能已经执行。
class Disconnected implements Exception {
  const Disconnected();
}

/// 电脑返回的错误。
class RequestFailed implements Exception {
  const RequestFailed(this.error);

  final ProtocolError error;

  bool isCode(String code) => switch (error) {
    CommandError(code: final actual) => actual == code,
    UnsupportedCapability() => false,
  };

  @override
  String toString() => switch (error) {
    CommandError(:final code, :final message) => '$code: $message',
    UnsupportedCapability(:final capability, :final message) => message ?? capability.value,
  };
}

/// 与一台电脑的业务连接：握手、收发命令、订阅会话，断线后自动重连并从断点续传。
class DaemonClient {
  DaemonClient({
    required this.dial,
    required this.onStatus,
    required this.onListChanged,
    required this.onActivities,
    this.retryDelays = const [
      Duration(milliseconds: 250),
      Duration(milliseconds: 500),
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
    ],
  });

  /// 只声明实际用到的能力。
  static const features = PeerFeatures(
    sessionManagement: true,
    sessionCollaboration: true,
    questionBatches: true,
    sessionActivity: true,
    snapshotPaging: true,
    heartbeat: true,
  );

  /// 心跳的时间由协议规定，见 `../protocol/docs/compatibility.md` 的“心跳”。
  static const _pingInterval = Duration(seconds: 15);
  static const _silenceLimit = Duration(seconds: 45);
  static const _resumeLimit = Duration(seconds: 10);

  /// 打开会话和往前翻时一次取的条数。
  ///
  /// 手机一屏约十行，连续的工具调用还会合成一行，50 条约够翻几屏；通常几十 KB，慢网络也能很快打开。
  static const pageSize = 50;

  /// 每条流的额度，用掉一半时补发。
  static const _creditWindow = 64;

  /// 建立连接。[cancelled] 完成时放弃，结果不再使用。
  final Future<Link> Function(Future<void> cancelled) dial;
  final void Function(ConnectionStatus status, Device? device) onStatus;
  final void Function(ListChangedList list) onListChanged;

  /// 会话活动摘要，来自读取的列表和之后的推送。按到达顺序同步调用，紧跟在列表后面的推送不会被旧值盖掉。
  final void Function(List<ActivitySummary> activities) onActivities;

  /// 第 n 次重连前的等待时间，超出后取最后一项。
  final List<Duration> retryDelays;

  /// 最近一次拨号，完成后它的结果作废。
  var _dialing = Completer<void>();
  Link? _link;
  bool _ready = false;

  /// 电脑在握手时声明的能力，断线期间保留上次的。
  var _hostFeatures = const PeerFeatures();
  bool _everOpened = false;
  int _attempt = 0;
  Timer? _retry;

  /// 定时发 `Ping`。
  Timer? _ping;

  /// 到时还没收到任何消息就算断线，收到时重新计时。
  Timer? _silence;

  /// App 在后台，不做心跳。
  bool _paused = false;

  /// 最近一次拨号失败的原因，连上后清空。
  DialFailure? failure;
  final _pending = <String, Completer<CommandResult>>{};
  final _subscriptions = <_Subscription>{};

  void start() => unawaited(_connect());

  /// 正在等待下次重连时立即重试，例如 App 回到前台。
  void retryNow() {
    if (_retry?.isActive ?? false) {
      _retry!.cancel();
      start();
    }
  }

  /// App 切到后台，停掉心跳。
  void pause() {
    _paused = true;
    _stopHeartbeat();
  }

  /// App 回到前台，立即确认连接还在。
  void resume() {
    _paused = false;
    if (!_ready) return;
    _startHeartbeat(_resumeLimit);
    if (_ping != null) _sendPing();
  }

  void _startHeartbeat(Duration limit) {
    if (_paused || !supports((features) => features.heartbeat)) return;
    _stopHeartbeat();
    _ping = Timer.periodic(_pingInterval, (_) => _sendPing());
    _silence = Timer(limit, _lost);
  }

  void _stopHeartbeat() {
    _ping?.cancel();
    _silence?.cancel();
    _ping = _silence = null;
  }

  void _sendPing() => _link!.send(const Ping());

  /// 放弃现在的连接，立即重新连接，已经停止重试的也重新开始。
  void reconnect() {
    close();
    _attempt = 0;
    start();
  }

  void close() {
    _retry?.cancel();
    _disconnect();
  }

  /// 双方都声明了某项能力，例如 `supports((features) => features.questionBatches)`。
  bool supports(bool? Function(PeerFeatures features) feature) =>
      feature(features) == true && feature(_hostFeatures) == true;

  /// 发送命令并等待结果。电脑返回错误时抛出 [RequestFailed]，断线时抛出 [Disconnected]。
  ///
  /// 断线后不知道写操作有没有执行时，用同一个 [requestId] 重发，电脑不会执行两次。
  Future<T> request<T extends CommandResult>(Command command, {String? requestId}) async {
    if (!_ready) throw const Disconnected();
    // 旧版会忽略读不懂的字段，把消息当成没带回答，不能试发。
    if (command case SendTurn(answers: _?) || SteerTurn(answers: _?)
        when !supports((features) => features.questionBatches)) {
      throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'questionBatches'));
    }
    if (command case GetSnapshot(limit: _?) when !supports((features) => features.snapshotPaging)) {
      throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'snapshotPaging'));
    }
    requestId ??= newRequestId();
    try {
      _link!.send(Request(requestId: requestId, command: command));
    } on NoiseProtocolException {
      // 超过一帧的上限，没有发出。电脑存不下时也返回这个错误码。
      throw const RequestFailed(CommandError(code: 'FrameTooLarge', message: 'Message exceeds 1 MiB'));
    }
    final result = await (_pending[requestId] = Completer()).future;
    if (result is! T) throw FormatException('Expected $T, got ${result.runtimeType}');
    return result;
  }

  /// 订阅会话。先用 [onSnapshot] 给出最近 [limit] 条，再按顺序交付之后的事件，断线重连后接着上次的位置继续。
  ///
  /// 落后太多时会再次调用 [onSnapshot]，之前的内容全部作废。电脑不支持分页时什么也收不到。返回取消订阅的函数。
  void Function() subscribe(
    String sessionId, {
    required void Function(Snapshot snapshot) onSnapshot,
    required void Function(SessionEvent event) onEvent,
    int limit = pageSize,
  }) {
    final subscription = _Subscription(sessionId, onSnapshot, onEvent, limit);
    _subscriptions.add(subscription);
    if (_ready) unawaited(_open(subscription));
    return () {
      _subscriptions.remove(subscription);
      if (subscription.streamId case final streamId?) _unsubscribe(streamId);
    };
  }

  Future<void> _connect() async {
    onStatus(_everOpened ? ConnectionStatus.reconnecting : ConnectionStatus.connecting, null);
    final dialing = _dialing = Completer();
    final Link link;
    try {
      link = await dial(dialing.future);
    } on ConnectionRejected catch (error) {
      if (dialing.isCompleted) return;
      return onStatus(
        error.reason == ConnectionRejectReason.version ? ConnectionStatus.incompatible : ConnectionStatus.untrusted,
        null,
      );
    } on DialFailure catch (error) {
      if (dialing.isCompleted) return;
      failure = error;
      return _retryLater();
    }
    if (dialing.isCompleted) return link.close();
    _link = link;
    void ended() {
      if (_link == link) _lost();
    }

    link.messages.listen(
      (json) {
        if (_link == link) _receive(json);
      },
      onError: (_) => ended(),
      onDone: ended,
      cancelOnError: true,
    );
    link.send(const Hello(versions: protocolVersions, features: features));
  }

  void _lost() {
    _disconnect();
    _retryLater();
  }

  void _retryLater() {
    onStatus(_everOpened ? ConnectionStatus.reconnecting : ConnectionStatus.connecting, null);
    _retry = Timer(retryDelays[min(_attempt++, retryDelays.length - 1)], start);
  }

  void _disconnect() {
    if (!_dialing.isCompleted) _dialing.complete();
    // 关闭时可能立即收到断开通知，先清空，免得当成意外断线去重连。
    final link = _link;
    _link = null;
    link?.close();
    _ready = false;
    _stopHeartbeat();
    final pending = _pending.values.toList();
    _pending.clear();
    for (final completer in pending) {
      completer.completeError(const Disconnected());
    }
    for (final subscription in _subscriptions) {
      subscription.streamId = null;
    }
  }

  void _receive(Object? json) {
    // 读不懂的消息也证明电脑还在。
    if (_silence != null) {
      _silence!.cancel();
      _silence = Timer(_silenceLimit, _lost);
    }
    Message? message;
    FormatException? malformed;
    try {
      message = decodeMessage(json);
    } on FormatException catch (error) {
      malformed = error;
    }
    if (message == null) {
      // 按兼容规则跳过读不懂的消息，但等着它的请求必须结束。
      if (json case {'requestId': final String requestId}) {
        _pending.remove(requestId)?.completeError(malformed ?? const FormatException('Unknown response'));
      }
      return;
    }
    if (!_ready) return _finishHello(message);
    switch (message) {
      case Response(:final requestId, :final result):
        if (result case ListSessionsResult(:final activities?)) onActivities(activities);
        _pending.remove(requestId)?.complete(result);
      case Error(:final requestId, :final error):
        _pending.remove(requestId)?.completeError(RequestFailed(error));
      case ListChanged(:final list):
        onListChanged(list);
      case ActivityUpdated(:final activity):
        onActivities([activity]);
      case StreamData(:final streamId, :final event):
        _deliver(streamId, event);
      default:
        break;
    }
  }

  void _finishHello(Message message) {
    if (message is! Welcome || message.version != negotiateVersion(protocolVersions, message.versions)) {
      // 版本不兼容，重试也不会变。
      _disconnect();
      return onStatus(ConnectionStatus.incompatible, null);
    }
    _ready = true;
    _hostFeatures = message.features ?? const PeerFeatures();
    _everOpened = true;
    _attempt = 0;
    failure = null;
    if (supports((features) => features.heartbeat)) _link!.stopPing();
    _startHeartbeat(_silenceLimit);
    for (final subscription in _subscriptions) {
      unawaited(_open(subscription));
    }
    onStatus(ConnectionStatus.open, message.device);
  }

  Future<void> _open(_Subscription subscription) async {
    final sessionId = subscription.sessionId;
    bool active() => _subscriptions.contains(subscription);
    try {
      if (subscription.needsSnapshot) {
        final snapshot = await request<Snapshot>(GetSnapshot(sessionId: sessionId, limit: subscription.limit));
        if (!active()) return;
        subscription.onSnapshot(snapshot);
        subscription
          ..cursor = snapshot.cursor
          ..needsSnapshot = false;
      }
      final Subscribed(:streamId) = await request(Subscribe(sessionId: sessionId, cursor: subscription.cursor));
      if (!active()) return _unsubscribe(streamId);
      subscription
        ..streamId = streamId
        ..consumed = 0;
      // 每条流的初始额度是 0。
      _link?.send(Credit(streamId: streamId, credit: _creditWindow));
    } on Disconnected {
      // 重连后会重新订阅。
    } on RequestFailed {
      // 会话刚被删除，列表更新后会取消订阅；或电脑不支持分页，界面会提示升级。
    }
  }

  void _deliver(String streamId, SessionEvent event) {
    final subscription = _subscriptions.where((item) => item.streamId == streamId).firstOrNull;
    if (subscription == null) return;
    if (event is SnapshotRequired) {
      subscription
        ..streamId = null
        ..needsSnapshot = true;
      unawaited(_open(subscription));
      return;
    }
    subscription.onEvent(event);
    subscription.cursor = event.seq;
    if (++subscription.consumed >= _creditWindow ~/ 2) {
      _link?.send(Credit(streamId: streamId, credit: subscription.consumed));
      subscription.consumed = 0;
    }
  }

  void _unsubscribe(String streamId) => request<Ok>(Unsubscribe(streamId: streamId)).ignore();
}

class _Subscription {
  _Subscription(this.sessionId, this.onSnapshot, this.onEvent, this.limit);

  final String sessionId;
  final void Function(Snapshot) onSnapshot;
  final void Function(SessionEvent) onEvent;
  final int limit;

  bool needsSnapshot = true;

  /// 已处理到的事件序号。
  int cursor = 0;
  String? streamId;

  /// 上次补发额度后收到的事件数。
  int consumed = 0;
}

final _random = Random.secure();

/// 电脑按请求 ID 保存写操作的结果，重启后也不能重复。
String newRequestId() => [for (var i = 0; i < 16; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
