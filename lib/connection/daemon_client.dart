import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'connection.dart';
import 'dial.dart';
import 'webrtc.dart';

export 'connection.dart' show Disconnected, RequestFailed;

part 'plugin_panels.dart';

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

/// 与一台电脑的业务连接：收发命令、订阅会话，断线后自动重连并从断点续传。
///
/// 已配对的电脑同时试直连和中继，先用中继时继续尝试直连。
class DaemonClient {
  DaemonClient({
    required this.dial,
    required this.onStatus,
    required this.onListChanged,
    required this.onActivities,
    required this.onRoutes,
    this.onDevice,
    this.onRuntimeUpdated,
    this.onPartners,
    this.onPlugin,
    this.onArtifact,
    this.onTodo,
    this.onNote,
    this.onSessionsDeleted,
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
    readSync: true,
    sessionImport: true,
    sessionCollaboration: true, // 引用对话、派活授权和取消委派共用这项协商。
    questionBatches: true,
    questionSkipping: true,
    backgroundTasks: true,
    sessionActivity: true,
    snapshotPaging: true,
    sessionImages: true,
    artifactFiles: true,
    artifacts: true,
    workbench: true,
    resourceAccess: true,
    attachments: true, // UploadAttachment 和 ReadAttachment 共用。
    heartbeat: true,
    relayService: true,
    hostRoutes: true,
    directChannel: true,
    directAssist: true,
    plugins: true,
    remoteRun: true, // 远端目录、创建、交接和命令列表。
    builtinPlugins: true,
    superAgentSettings: true,
    pluginPanels: true,
    displaySettings: true,
    agentApproval: true,
    assistSettings: true,
    inputSuggestions: true,
    instructionSettings: true,
    questionCards: true,
    proxySettings: true,
    contextRefresh: true,
    projectAvatars: true,
    projectRemoval: true,
    projectDirectories: true,
    projectSetup: true,
    sessionOrganization: true,
    topics: true,
    partners: true,
    inputCommands: true,
    fileSearch: true,
    remoteProjects: true,
    steerReferences: true,
    favoriteModels: true,
    logExport: true,
    messageSearch: true,
    usageHistory: true,
    sessionDeletion: true,
    sessionWorktree: true,
  );

  static const _relayDelays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 5),
    // 不能再长：开着 VPN 或换到另一个 Wi-Fi 时，不一定收得到网络变化的通知，见 [networkChanged]。
    Duration(seconds: 10),
  ];

  /// 已经连上，再试更优途径的间隔。
  static const _upgradeDelays = [
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  /// 用上 relay 后协商 WebRTC 的间隔。第一次留点时间给直连，它通常很快就有结果。
  static const _webRtcDelays = [
    Duration(seconds: 2),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  /// WebRTC 用满这么久才算稳定，之后断开不拉长下次协商的间隔。
  static const _stableAfter = Duration(minutes: 1);

  /// relay 限流时至少隔这么久。
  static const _limitedDelay = Duration(minutes: 1);

  /// 网络变化后等这么久再处理，期间的其他通知合并进来。
  static const _settleDelay = Duration(seconds: 1);

  /// 打开会话和往前翻时一次取的条数。
  ///
  /// 手机一屏约十行，连续的工具调用还会合成一行，50 条约够翻几屏；通常几十 KB，慢网络也能很快打开。
  static const pageSize = 50;

  /// 每条流的额度，用掉一半时补发。
  static const _creditWindow = 64;

  /// 用一种途径建立连接。没有这种途径时返回 null，[cancelled] 完成时放弃，结果不再使用。
  final Future<Link>? Function(Transport transport, Future<void> cancelled) dial;

  /// 状态变化时调用。换到更优的途径后会再次以 `open` 调用，按连接订阅的列表要重新读取。
  final void Function(ConnectionStatus status, Device? device) onStatus;
  final void Function(ListChangedList list) onListChanged;
  final void Function(Device device)? onDevice;

  /// 会话活动摘要，来自读取的列表和之后的推送。按到达顺序同步调用，紧跟在列表后面的推送不会被旧值盖掉。
  final void Function(List<ActivitySummary> activities) onActivities;

  /// 电脑推送的最新地址，要立即保存。
  final void Function(HostRoutes routes) onRoutes;

  /// 订阅 Agent 列表后收到的实时更新（探测完成、额度刷新、更新完成等）。
  final void Function(Runtime runtime)? onRuntimeUpdated;

  /// 电脑推送的全部搭档。
  final void Function(List<Partner> partners)? onPartners;
  final void Function(PluginUpdated update)? onPlugin;
  final void Function(ArtifactUpdated update)? onArtifact;
  final void Function(TodoUpdated update)? onTodo;
  final void Function(NoteUpdated update)? onNote;
  final void Function(List<String> sessionIds)? onSessionsDeleted;
  final viewChanged = ValueNotifier<PluginViewChanged?>(null);

  /// 直连第 n 次重试前的等待时间，超出后取最后一项。
  final List<Duration> retryDelays;

  final _dialers = {for (final transport in Transport.values) transport: _Dialer()};

  /// 正在用的连接。
  Connection? _current;

  /// 面板流的编号只在打开它的连接内有效，换途径后由页面重新打开。
  PluginPanels? _panels;
  PluginPanels? get panels => _panels;

  /// 用上 WebRTC 后计时，到时算稳定。
  Timer? _stable;

  /// 已被取代，等在途的请求结束后关闭的连接。
  final _replaced = <Connection>{};

  /// 电脑在握手时声明的能力，断线期间保留上次的。
  var _hostFeatures = const PeerFeatures();

  /// 电脑在握手时告知的 daemon 版本，断线期间保留上次的。
  String? _daemonVersion;
  String? get daemonVersion => _daemonVersion;
  bool _everOpened = false;
  bool _stopped = true;
  RelayTier? _tier;
  RelayTier? get relayTier => _tier;
  bool get ordinary => _tier == RelayTier.ordinary;

  /// App 在后台，不拨号也不做心跳。
  bool _paused = false;
  bool get paused => _paused;

  /// 收到网络变化的通知，等着处理。
  Timer? _settling;
  final _subscriptions = <_Subscription>{};

  /// 正在用的途径。
  Transport? get transport => _current?.transport;

  /// 正在用的直连地址。
  String? get address => _current?.address;

  /// 中继能区分电脑在不在线。还在等它时，仅提示已知的信令限流。
  DialFailure? get failure {
    if (_current != null) return null;
    final relay = _dialers[Transport.relay]!;
    if (!relay.available) return _dialers[Transport.direct]!.failure;
    return relay.failure ?? (_dialers[Transport.webrtc]!.limited ? DialFailure.relayLimited : null);
  }

  /// 用已配对的身份连接电脑。
  void start() {
    _stopped = false;
    _notifyWaiting();
    _dialAll();
  }

  /// 已知地址和 relay 一起拨，谁先连上先用谁，不等打洞。
  /// 打洞接在已知地址后面，先用上 relay 时在后台继续，成功后换过去，见 [_adopt]。
  void _dialAll() {
    unawaited(_dial(Transport.direct, first: true));
    unawaited(_dial(Transport.relay));
  }

  /// 直连类的途径依次试。
  void _next(Transport transport) {
    if (_current != null || _stopped || transport.index >= Transport.assist.index) return;
    final next = Transport.values[transport.index + 1];
    if (_dialers[next]!.limited) return _next(next);
    unawaited(_dial(next, first: true));
  }

  /// 正在等待下次重试的立即重试。被 relay 限流的仍然等够时间。
  void retryNow() {
    for (final MapEntry(key: transport, value: dialer) in _dialers.entries) {
      if (dialer.waiting) unawaited(_dial(transport, first: dialer.first));
    }
  }

  /// 电脑换了直连地址，立即用新的试一次，WebRTC 也重新协商。
  void addressesChanged() {
    if (transport == Transport.direct) return;
    _dialers[Transport.direct]!.reset();
    unawaited(_dial(Transport.direct));
    _restart(Transport.webrtc);
  }

  /// 撤回辅助直连路由时，立即停止尚未接通的协商。
  void cancelAssist() => _dialers[Transport.assist]!.reset();

  /// 手机的网络变了，和回到前台一样处理。在后台时不管，回来时自然会处理。
  void networkChanged() {
    if (_paused || (_settling?.isActive ?? false)) return;
    _settling = Timer(_settleDelay, resume);
  }

  /// 在正用着的 relay 连接上交换 WebRTC 的 offer 和 answer。换了途径就作废，不重发。
  Future<String> openDirectChannel(String offer) async {
    final connection = _current;
    if (connection?.transport != Transport.relay) throw const Disconnected();
    final result = await connection!.request<DirectChannelAnswer>(OpenDirectChannel(offer: offer), newRequestId());
    return result.answer;
  }

  /// App 切到后台，停掉心跳，不再开始新的拨号。
  void pause() {
    _paused = true;
    _settling?.cancel();
    _current?.pause();
  }

  /// App 回到前台，或网络变了：立即确认连接还在，其他途径重新拨号，间隔从头算。
  void resume() {
    _paused = false;
    // 被取代的连接也可能悄悄断了，在途的请求要等它关闭才会在新连接上重发。
    for (final connection in [?_current, ..._replaced]) {
      connection.resume();
    }
    if (_stopped) return;
    if (_current == null) {
      for (final dialer in _dialers.values) {
        if (!dialer.limited && dialer.failure != DialFailure.relayUnsupported) dialer.reset();
      }
      _dialAll();
      return;
    }
    for (final MapEntry(key: transport, value: dialer) in _dialers.entries) {
      dialer.attempt = 0;
      _restart(transport);
    }
  }

  /// 放弃现在的连接，立即重新连接，已经停止重试的也重新开始。
  void reconnect() {
    close();
    start();
  }

  void close() {
    _stopped = true;
    for (final dialer in _dialers.values) {
      dialer.reset();
    }
    _stable?.cancel();
    _settling?.cancel();
    final open = [?_current, ..._replaced];
    _current = null;
    _panels?.dispose();
    _panels = null;
    _replaced.clear();
    for (final connection in open) {
      connection.close();
    }
  }

  /// 双方都声明了某项能力，例如 `supports((features) => features.questionBatches)`。
  bool supports(bool? Function(PeerFeatures features) feature) =>
      feature(features) == true && feature(_hostFeatures) == true;

  bool get resourceAccess => !ordinary && supports((f) => f.resourceAccess);

  bool supportsResource(String kind) =>
      !ordinary &&
      switch (kind) {
        'todo' || 'note' => supports((f) => f.workbench),
        'artifact' => supports((f) => f.artifacts),
        _ => false,
      };

  bool get remoteRun => !ordinary && supports((f) => f.remoteRun);

  /// 发送命令并等待结果。电脑返回错误时抛出 [RequestFailed]，断线时抛出 [Disconnected]。
  ///
  /// 断线后不知道写操作有没有执行时，用同一个 [requestId] 重发，电脑不会执行两次。
  Future<T> request<T extends CommandResult>(Command command, {String? requestId}) async {
    requestId ??= newRequestId();
    final remote =
        command is ListRemoteRuntimes ||
        command is CreateSession && command.remote != null ||
        command is Handoff && command.remote != null ||
        command is ListCommands && command.remote != null;
    final resources = switch (command) {
      SendTurn(:final resourceReferences) ||
      SteerTurn(:final resourceReferences) ||
      OpenTopic(message: TopicMessage(:final resourceReferences)) => resourceReferences,
      _ => null,
    };
    ResourceReference? unsupported() => resources
        ?.where(
          (ref) => ref.pluginId == 'workbench' && (ref.source == null ? !supportsResource(ref.kind) : !resourceAccess),
        )
        .firstOrNull;
    while (true) {
      final connection = _current;
      if (connection == null) throw const Disconnected();
      // 途径变了也要重新检查。旧版可能忽略 remote，把任务交给本机同名 Agent。
      if ((command is PreviewProject ||
              command is CreateDirectory ||
              command is AddProject && command.settings != null ||
              command is UpdateProject &&
                  (command.avatarSource != null ||
                      command.expectedAvatarId != null ||
                      command.avatarShape != null ||
                      command.letterColor != null ||
                      command.imageBackground != null)) &&
          !supports((f) => f.projectSetup)) {
        throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'projectSetup'));
      }
      if (command is ReadArtifactFile && (ordinary || !supports((f) => f.artifactFiles))) {
        throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'artifactFiles'));
      }
      if ((command is GrantResource || command is GetTodo || command is ImportTodo) && !resourceAccess) {
        throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'resourceAccess'));
      }
      final needsWorkbench = switch (command) {
        GetTodo() ||
        ImportTodo() ||
        ListTodos() ||
        CreateTodo() ||
        UpdateTodo() ||
        DeleteTodo() ||
        ListNotes() ||
        GetNote() ||
        FetchNote() ||
        SaveNote() ||
        UpdateNote() ||
        DeleteNote() ||
        ReadArtifactFile(source: ReadArtifactFileSource.note) => true,
        _ => false,
      };
      if (needsWorkbench && (ordinary || !supports((f) => f.workbench))) {
        throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'workbench'));
      }
      final needsArtifacts = switch (command) {
        ListArtifacts() ||
        GetArtifact() ||
        DeleteArtifact() ||
        ReadArtifactFile(source: ReadArtifactFileSource.artifact) => true,
        _ => false,
      };
      if (needsArtifacts && (ordinary || !supports((f) => f.artifacts))) {
        throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'artifacts'));
      }
      if (unsupported() case final ref?) {
        throw RequestFailed(
          CommandError(
            code: 'PeerUnsupported',
            message: ref.source != null
                ? 'resourceAccess'
                : ref.kind == 'artifact'
                ? 'artifacts'
                : 'workbench',
          ),
        );
      }
      if (remote && !remoteRun) {
        throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'remoteRun'));
      }
      try {
        return await connection.request(command, requestId);
      } on Disconnected {
        // 换了途径，旧连接没等到结果就断了：在新连接上重发。
        // 基础中继不能核对原资源命令。这时仍未确认送达，不能当作明确拒绝后另发。
        if (_current == null || _current == connection || remote && !remoteRun || unsupported() != null) rethrow;
      }
    }
  }

  /// 不再需要这个请求的结果，让电脑停下。
  void cancel(String requestId) => _current?.send(Cancel(requestId: requestId));

  /// 订阅会话。先用 [onSnapshot] 给出最近 [limit] 条，再按顺序交付之后的事件，断线重连后接着上次的位置继续。
  ///
  /// 落后太多时会再次调用 [onSnapshot]，之前的内容全部作废。电脑不支持分页时什么也收不到。返回取消订阅的函数。
  ///
  /// [onLive] 说明内容是不是最新的：断线后为 false，重连并补齐漏掉的事件后为 true。换途径时不变。
  ///
  /// 没读到时调用 [onFailed]，断线不算。重连后会自动重取，连着时要重新订阅。
  void Function() subscribe(
    String sessionId, {
    required void Function(Snapshot snapshot) onSnapshot,
    required void Function(SessionEvent event) onEvent,
    void Function(bool live)? onLive,
    void Function()? onCaughtUp,
    void Function(Exception error)? onFailed,
    int limit = pageSize,
  }) {
    final subscription = _Subscription(sessionId, onSnapshot, onEvent, onLive, onCaughtUp, onFailed, limit);
    _subscriptions.add(subscription);
    if (_current != null) unawaited(_open(subscription));
    return () {
      _subscriptions.remove(subscription);
      if (subscription.streamId case final streamId?) _unsubscribe(streamId);
    };
  }

  void _notifyWaiting() => onStatus(_everOpened ? ConnectionStatus.reconnecting : ConnectionStatus.connecting, null);

  /// 正在拨或等着重试的从头来过，已经停下的不管。WebRTC 仍先给直连一点时间。
  void _restart(Transport transport) {
    final dialer = _dialers[transport]!;
    if (dialer.limited || (dialer.dialing == null && !dialer.waiting)) return;
    if (transport != Transport.webrtc) return unawaited(_dial(transport));
    dialer.reset();
    _retryLater(transport);
  }

  /// 用一种途径拨号并协商，放弃它上一次的尝试。App 在后台时留到回来再拨。
  Future<void> _dial(Transport transport, {bool first = false}) async {
    final dialer = _dialers[transport]!;
    if (_stopped || dialer.limited || dialer.failure == DialFailure.relayUnsupported) return;
    // 限流到期时可能已换到更优的途径。
    if (_current != null && transport.index >= _current!.transport.index) return dialer.stop();
    dialer.cancel();
    dialer.first = first;
    if (_paused) {
      dialer.waiting = true;
      return;
    }
    final cancelled = Completer<void>();
    final dialed = dial(transport, cancelled.future);
    dialer.available = dialed != null;
    if (dialed == null) {
      if (first) _next(transport);
      return;
    }
    dialer.dialing = cancelled;
    final Connection connection;
    try {
      final link = await dialed;
      unawaited(cancelled.future.then((_) => link.close()));
      connection = await Connection.negotiate(link, transport, features);
    } on Exception catch (error) {
      if (cancelled.isCompleted) return;
      dialer.dialing = null;
      if (error is WebRtcUnsupported) {
        if (first) _next(transport);
        return;
      }
      if (error case ConnectionRejected(:final reason) when _current == null && transport != Transport.assist) {
        close();
        return onStatus(
          reason == ConnectionRejectReason.version ? ConnectionStatus.incompatible : ConnectionStatus.untrusted,
          null,
        );
      }
      dialer.failure = error is DialFailure ? error : DialFailure.handshake;
      _retryLater(transport);
      if (first) _next(transport);
      if (_current == null && (transport == Transport.relay || failure != null)) _notifyWaiting();
      return;
    }
    if (cancelled.isCompleted) return connection.close();
    _adopt(connection);
  }

  void _retryLater(Transport transport, {bool first = false}) {
    final dialer = _dialers[transport]!;
    if (dialer.failure == DialFailure.relayUnsupported) return;
    final delays = switch (transport) {
      Transport.webrtc => _webRtcDelays,
      Transport.assist => const [Duration(seconds: 10), Duration(seconds: 30), Duration(minutes: 1)],
      _ when _current != null => _upgradeDelays,
      Transport.direct => retryDelays,
      Transport.relay => _relayDelays,
    };
    final delay = dialer.failure == DialFailure.relayLimited
        ? _limitedDelay
        : delays[min(dialer.attempt++, delays.length - 1)];
    dialer
      ..first = first
      ..waiting = true
      ..retry = Timer(delay, () => _dial(transport, first: first));
  }

  /// 换用刚协商好的 [next]，所有途径都从这里接上。
  ///
  /// [next] 是第一条，或比正在用的更优，因为连上后只有更优的途径还在拨号。
  /// 新请求和订阅立即转到 [next]，订阅从处理到的位置接上。旧连接只等在途的请求，全部结束后关闭。
  void _adopt(Connection next) {
    final old = _current;
    _current = next;
    _dialers[next.transport]!.dialing = null;
    for (final MapEntry(key: transport, value: dialer) in _dialers.entries) {
      // 更优的还在拨，之后按连上后的间隔重试。
      if (transport.index >= next.transport.index && !dialer.limited) dialer.stop();
      // WebRTC 刚用上就断的，次数留到下次协商，见 [_lost]。
      if (transport != Transport.webrtc) dialer.attempt = 0;
    }
    _stable?.cancel();
    if (next.transport == Transport.relay) {
      final rtc = _dialers[Transport.webrtc]!;
      if (next.welcome.features?.directChannel == true) {
        // 后台有打洞在试，旧版辅助直连不再重复试。
        cancelAssist();
        if (rtc.dialing == null && !rtc.waiting) _retryLater(Transport.webrtc);
      }
    }
    if (next.transport == Transport.webrtc) {
      _stable = Timer(_stableAfter, () => _dialers[Transport.webrtc]!.attempt = 0);
    }
    final previousOrdinary = ordinary;
    _tier = next.welcome.relayTier;
    // 基础中继的待审批内容要在新连接上重新核对，恢复完整连接时也补回省略的内容。
    if (_everOpened && (previousOrdinary || ordinary)) {
      for (final subscription in _subscriptions) {
        subscription.needsSnapshot = true;
        subscription.live = false;
      }
    }
    _hostFeatures = next.welcome.features ?? const PeerFeatures();
    if (next.welcome.daemon?.version case final version? when version.isNotEmpty) {
      _daemonVersion = version;
    }
    _panels?.dispose();
    _panels = supports((f) => f.pluginPanels) && supports((f) => f.plugins) ? PluginPanels(next) : null;
    _everOpened = true;
    next.listen(paused: _paused, onMessage: (message) => _receive(next, message), onLost: () => _lost(next));
    final subscribed = Future.wait([for (final subscription in _subscriptions) _open(subscription)]);
    onStatus(ConnectionStatus.open, next.welcome.device);
    if (old != null) unawaited(_retire(old, subscribed));
  }

  Future<void> _retire(Connection old, Future<void> subscribed) async {
    _replaced.add(old);
    await subscribed;
    await old.drain();
    _replaced.remove(old);
  }

  void _lost(Connection connection) {
    if (connection != _current) return;
    _current = null;
    _panels?.dispose();
    _panels = null;
    for (final subscription in _subscriptions) {
      subscription.live = false;
    }
    _stable?.cancel();
    for (final MapEntry(key: path, value: dialer) in _dialers.entries) {
      if (dialer.limited) continue;
      if (path == Transport.webrtc && connection.transport == Transport.webrtc) {
        dialer.stop();
      } else {
        dialer.reset();
      }
    }
    final immediate =
        connection.checking || connection.transport == Transport.webrtc || connection.transport == Transport.assist;
    if (immediate) {
      _dialAll();
    } else {
      _retryLater(Transport.direct, first: true);
      if (!_dialers[Transport.relay]!.limited) _retryLater(Transport.relay);
    }
    _notifyWaiting();
  }

  void _receive(Connection connection, Message message) {
    // 换掉的连接只等响应。它的推送在新连接上会重新得到，迟到的旧值不能盖掉新的。
    if (connection != _current) return;
    switch (message) {
      case Response(result: ListSessionsResult(:final activities?)):
        onActivities(activities);
      case ListChanged(:final list):
        onListChanged(list);
      case SessionsDeleted(:final sessionIds):
        onSessionsDeleted?.call(sessionIds);
      case ActivityUpdated(:final activity):
        onActivities([activity]);
      // 按收帧顺序应用改名响应和其他设备的推送。
      case Response(result: final Device device) || DeviceUpdated(:final device):
        onDevice?.call(device);
      case HostRoutes():
        onRoutes(message);
      case RuntimeUpdated(:final runtime):
        onRuntimeUpdated?.call(runtime);
      case PartnersUpdated(:final partners):
        onPartners?.call(partners);
      case PluginViewChanged():
        viewChanged.value = message;
      case NoteUpdated():
        if (!ordinary && supports((f) => f.workbench)) onNote?.call(message);
      case TodoUpdated():
        if (!ordinary && supports((f) => f.workbench)) onTodo?.call(message);
      case ArtifactUpdated():
        if (!ordinary && supports((f) => f.artifacts)) onArtifact?.call(message);
      case Response(result: final PluginInfo plugin):
        onPlugin?.call(PluginUpdated(pluginId: plugin.manifest.id, plugin: plugin));
      case PluginUpdated():
        onPlugin?.call(message);
        _panels?.receive(message);
      case PluginPanelData() || StreamEnd():
        _panels?.receive(message);
      case StreamData(:final streamId, :final event):
        _deliver(streamId, event);
      default:
        break;
    }
  }

  Future<void> _open(_Subscription subscription) async {
    final connection = _current!;
    final sessionId = subscription.sessionId;
    // 从这里起只认新的流，旧连接上的不再交付。
    subscription.streamId = null;
    bool active() => connection == _current && _subscriptions.contains(subscription);
    final resuming = !subscription.needsSnapshot;
    try {
      if (subscription.needsSnapshot) {
        final snapshot = await connection.request<Snapshot>(
          GetSnapshot(sessionId: sessionId, limit: subscription.limit),
          newRequestId(),
        );
        if (!active()) return;
        subscription
          ..live = true
          ..onSnapshot(snapshot)
          ..cursor = snapshot.cursor
          ..needsSnapshot = false;
      }
      final Subscribed(:streamId, :highWater) = await connection.request(
        Subscribe(sessionId: sessionId, cursor: subscription.cursor),
        newRequestId(),
      );
      if (connection != _current) return;
      if (!active()) return _unsubscribe(streamId);
      subscription
        ..streamId = streamId
        ..highWater = highWater
        ..consumed = 0
        ..catchUp();
      // 每条流的初始额度是 0。
      connection.send(Credit(streamId: streamId, credit: _creditWindow));
    } on Disconnected {
      // 重连后会重新订阅。
    } on Exception catch (error) {
      if (!active()) return;
      // 电脑恢复了旧数据，上次的位置比它现有的还新：重取首屏。刚取的首屏不会这样，所以只重取一次。
      if (resuming && error is RequestFailed && error.isCode('InvalidCursor')) {
        subscription.needsSnapshot = true;
        return _open(subscription);
      }
      subscription
        ..live = false
        ..onFailed?.call(error);
    }
  }

  void _deliver(String streamId, SessionEvent event) {
    final subscription = _subscriptions.where((item) => item.streamId == streamId).firstOrNull;
    if (subscription == null) return;
    if (event is SnapshotRequired) {
      subscription
        ..streamId = null
        ..live = false
        ..needsSnapshot = true;
      unawaited(_open(subscription));
      return;
    }
    subscription
      ..onEvent(event)
      ..cursor = event.seq
      ..catchUp();
    if (++subscription.consumed >= _creditWindow ~/ 2) {
      _current?.send(Credit(streamId: streamId, credit: subscription.consumed));
      subscription.consumed = 0;
    }
  }

  void _unsubscribe(String streamId) => _current?.request<Ok>(Unsubscribe(streamId: streamId), newRequestId()).ignore();
}

/// 一种途径的拨号和重试。
class _Dialer {
  /// 正在进行的拨号，完成它就是放弃。连上后清空，此后由 [Connection] 负责关闭。
  Completer<void>? dialing;
  Timer? retry;

  /// 等着下次拨号：[retry] 到时，或 App 回到前台。
  bool waiting = false;
  bool first = false;

  /// 上次连上或断开后失败的次数。
  int attempt = 0;

  /// 有没有这种途径。
  bool available = false;
  DialFailure? failure;

  /// 被 relay 限流，还没等够时间。
  bool get limited => failure == DialFailure.relayLimited && (retry?.isActive ?? false);

  void cancel() {
    retry?.cancel();
    waiting = false;
    dialing?.complete();
    dialing = null;
  }

  void stop() {
    cancel();
    failure = null;
  }

  void reset() {
    stop();
    attempt = 0;
  }
}

class _Subscription {
  _Subscription(this.sessionId, this.onSnapshot, this.onEvent, this.onLive, this.onCaughtUp, this.onFailed, this.limit);

  final String sessionId;
  final void Function(Snapshot) onSnapshot;
  final void Function(SessionEvent) onEvent;
  final void Function(bool)? onLive;
  final void Function()? onCaughtUp;

  final void Function(Exception)? onFailed;
  final int limit;

  bool needsSnapshot = true;

  /// 已处理到的事件序号。
  int cursor = 0;
  String? streamId;

  /// 订阅时电脑上最新的事件序号，处理到这里才算补齐。
  int? highWater;

  /// 上次补发额度后收到的事件数。
  int consumed = 0;

  bool _live = false;

  set live(bool value) {
    if (value == _live) return;
    _live = value;
    onLive?.call(value);
  }

  void catchUp() {
    if (highWater == null || cursor < highWater!) return;
    highWater = null;
    live = true;
    onCaughtUp?.call();
  }
}

final _random = Random.secure();

/// 电脑按请求 ID 保存写操作的结果，重启后也不能重复。
String newRequestId() => [for (var i = 0; i < 16; i++) _random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

/// 随机的 UUID。
String newUuid() {
  final hex = newRequestId();
  return [
    hex.substring(0, 8),
    hex.substring(8, 12),
    '4${hex.substring(13, 16)}',
    'a${hex.substring(17, 20)}',
    hex.substring(20),
  ].join('-');
}
