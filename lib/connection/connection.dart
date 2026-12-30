import 'dart:async';

import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'dial.dart';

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

/// 一条完成 `Hello`/`Welcome` 的连接：匹配请求和响应，用心跳发现断线。断开后作废。
class Connection {
  Connection._(this._link, this._incoming, this.transport, this.welcome, this._features);

  /// 心跳的时间由协议规定，见 `../protocol/docs/compatibility.md` 的“心跳”。
  static const _pingInterval = Duration(seconds: 15);
  static const _silenceLimit = Duration(seconds: 45);
  static const _resumeLimit = Duration(seconds: 3);

  /// 在 [link] 上协商。版本不兼容时抛出 [ConnectionRejected]，断开或没有回音时抛出 [DialFailure]。
  ///
  /// 之后的消息先攒着，等 [listen] 时交付。
  static Future<Connection> negotiate(Link link, Transport transport, PeerFeatures features) async {
    final first = Completer<Object?>();
    final incoming = link.messages.listen(null, cancelOnError: true);
    incoming
      ..onData((json) {
        incoming.pause();
        first.complete(json);
      })
      ..onError((_) => first.completeError(DialFailure.handshake))
      ..onDone(() => first.completeError(DialFailure.handshake));
    link.send(Hello(versions: protocolVersions, features: features));
    try {
      final message = decodeMessage(
        await first.future.timeout(const Duration(seconds: 10), onTimeout: () => throw DialFailure.handshake),
      );
      if (message is! Welcome || message.version != negotiateVersion(protocolVersions, message.versions)) {
        throw const ConnectionRejected(ConnectionRejectReason.version);
      }
      return Connection._(link, incoming, transport, message, features);
    } on FormatException {
      link.close();
      throw const ConnectionRejected(ConnectionRejectReason.version);
    } on Exception {
      link.close();
      rethrow;
    }
  }

  final Link _link;
  final StreamSubscription<Object?> _incoming;
  final Transport transport;
  final Welcome welcome;
  final PeerFeatures _features;
  final _pending = <String, Completer<CommandResult>>{};
  late void Function() _onLost;
  bool _closed = false;

  /// 等结果的请求都结束后完成。
  Completer<void>? _idle;

  /// 定时发 `Ping`。
  Timer? _ping;

  /// 到时还没收到任何消息就算断线，收到时重新计时。
  Timer? _silence;

  /// 直连用的地址，经 relay 时为 null。
  String? get address => _link.address;

  bool _supports(bool? Function(PeerFeatures features) feature) =>
      feature(_features) == true && feature(welcome.features ?? const PeerFeatures()) == true;

  /// 开始交付消息。[onMessage] 按到达顺序同步调用，响应也先经过它再交给请求方，不会被后面的推送赶超。
  /// [onLost] 在意外断开时调用一次。
  void listen({
    required bool paused,
    required void Function(Message message) onMessage,
    required void Function() onLost,
  }) {
    _onLost = onLost;
    _incoming
      ..onData((json) => _receive(json, onMessage))
      ..onError((_) => _lost())
      ..onDone(_lost)
      ..resume();
    if (_supports((features) => features.heartbeat)) _link.stopPing();
    if (!paused) _startHeartbeat(_silenceLimit);
  }

  /// 回到前台后还没收到过消息。只给这条旧连接一次立即重拨的机会。
  bool checking = false;

  /// App 切到后台，停掉心跳。
  void pause() {
    _ping?.cancel();
    _silence?.cancel();
    _ping = _silence = null;
  }

  /// App 回到前台，立即确认连接还在。
  void resume() {
    checking = true;
    _startHeartbeat(_resumeLimit);
    if (_ping != null) send(const Ping());
  }

  void _startHeartbeat(Duration limit) {
    if (!_supports((features) => features.heartbeat)) return;
    pause();
    _ping = Timer.periodic(_pingInterval, (_) => send(const Ping()));
    _silence = Timer(limit, _lost);
  }

  void send(Message message) => _link.send(message);

  Future<T> request<T extends CommandResult>(Command command, String requestId) async {
    if (_closed) throw const Disconnected();
    // 老版本会忽略 worktree，在原目录创建对话。换连接后也要检查。
    if (command case ListWorktreeBranches() || CreateSession(worktree: _?)
        when !_supports((features) => features.sessionWorktree)) {
      throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'sessionWorktree'));
    }
    // 旧版会忽略读不懂的字段，把消息当成没带回答，不能试发。
    if (command case SkipQuestion() || SendTurn(skipQuestions: _?) || SteerTurn(skipQuestions: _?)
        when !_supports((features) => features.questionSkipping)) {
      throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'questionSkipping'));
    }
    if (command case SendTurn(answers: _?) || SteerTurn(answers: _?)
        when !_supports((features) => features.questionBatches)) {
      throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'questionBatches'));
    }
    if (command is ReadAttachment && !_supports((features) => features.attachments)) {
      throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'attachments'));
    }
    if (command is ReadSessionImage && !_supports((features) => features.sessionImages)) {
      throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'sessionImages'));
    }
    if (command is ReadLogs && !_supports((features) => features.logExport)) {
      throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'logExport'));
    }
    if (command case GetSnapshot(limit: _?) when !_supports((features) => features.snapshotPaging)) {
      throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'snapshotPaging'));
    }
    try {
      send(Request(requestId: requestId, command: command));
    } on NoiseProtocolException {
      // 超过一帧的上限，没有发出。电脑存不下时也返回这个错误码。
      throw const RequestFailed(CommandError(code: 'FrameTooLarge', message: 'Message exceeds 1 MiB'));
    }
    final result = await (_pending[requestId] = Completer()).future;
    if (result is! T) throw FormatException('Expected $T, got ${result.runtimeType}');
    return result;
  }

  void _receive(Object? json, void Function(Message) onMessage) {
    checking = false;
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
        _take(requestId)?.completeError(malformed ?? const FormatException('Unknown response'));
      }
      return;
    }
    onMessage(message);
    switch (message) {
      case Response(:final requestId, :final result):
        _take(requestId)?.complete(result);
      case Error(:final requestId, :final error):
        _take(requestId)?.completeError(RequestFailed(error));
      default:
        break;
    }
  }

  Completer<CommandResult>? _take(String requestId) {
    final completer = _pending.remove(requestId);
    if (_pending.isEmpty) _finish();
    return completer;
  }

  void _finish() {
    if (_idle case final idle? when !idle.isCompleted) idle.complete();
  }

  /// 等已发出的请求都有结果再关闭。
  Future<void> drain() async {
    if (_pending.isNotEmpty) await (_idle = Completer()).future;
    close();
  }

  void _lost() {
    if (_closed) return;
    // 先通知，等结果的请求结束时才能看到新的状态。
    _onLost();
    close();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    pause();
    _incoming.cancel().ignore();
    _link.close();
    final pending = _pending.values.toList();
    _pending.clear();
    for (final completer in pending) {
      completer.completeError(const Disconnected());
    }
    _finish();
  }
}
