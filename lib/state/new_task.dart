import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'computer.dart';
import 'message_input.dart';
import 'model_config.dart';

/// 在一台电脑上新建任务：第一条消息、各项选择，以及创建途中断线后的核对。
///
/// 没选过的 Agent、模型、深度和放行方式沿用这台设备上次用的，见 `LastChoices`。
class NewTask extends ChangeNotifier {
  NewTask(this._computer, this.text);

  final Computer _computer;

  /// 第一条消息。会话建好后转到会话的输入框，由会话发出。
  final MessageInput text;

  /// 为 null 表示还没读到。
  List<Runtime>? runtimes;

  /// 读取 Agent 失败的原因。
  Object? loadError;

  /// 没建成的原因。
  Object? failure;

  /// 创建途中断线，不知道建成没有，连上后会核对。
  bool interrupted = false;

  /// 正在创建，完成时给出会话，没建成时为 null。
  Future<Session?>? starting;

  bool _loaded = false;
  Completer<void>? _reconnected;

  String? _projectId;
  String? _runtimeId;
  SessionConfig? _config;

  List<Project> get projects => [
    for (final project in _computer.projects)
      if (project.kind != ProjectKind.scratch) project,
  ];

  Project? get project => projects.where((item) => item.id == _projectId).firstOrNull ?? projects.firstOrNull;

  static bool usable(Runtime runtime) => (runtime.discoveryStatus ?? .ready) == .ready;

  static bool _checking(Runtime runtime) => runtime.discoveryStatus == .discovering;

  /// 还有 Agent 在检测，结果出来前可能定不下默认用哪个。
  bool get checking => runtimes?.any(_checking) ?? loadError == null;

  /// 依次取选好的、上次用的、第一个能用的。排在前面的还在检测时先不定，免得换来换去。
  Runtime? get runtime {
    final all = runtimes ?? const <Runtime>[];
    final first = [
      for (final id in [_runtimeId, _computer.choices.runtimeOf(_computer.host.id)])
        ...all.where((item) => item.id == id),
      ...all,
    ].where((item) => usable(item) || _checking(item)).firstOrNull;
    return first != null && usable(first) ? first : null;
  }

  /// 没动过时是这个 Agent 上次用的整套。
  SessionConfig get config => switch (runtime) {
    null => const SessionConfig(),
    final runtime => switch (_config) {
      null => _computer.choices.configOf(runtime),
      final picked => completeConfig(runtime, picked),
    },
  };

  void pickProject(String id) {
    _projectId = id;
    notifyListeners();
  }

  /// 换 Agent 后用它上次的那一套。
  void pickRuntime(String id) {
    if (id != runtime?.id) _pick(id, null);
  }

  void configure(SessionConfig config) => _pick(runtime!.id, config);

  void pickMode(PermissionMode? mode) =>
      _pick(runtime!.id, SessionConfig(modelId: config.modelId, options: config.options, permissionMode: mode));

  /// 原来的权限留着，同意方案后电脑会恢复它。
  void pickPlan() {
    final SessionConfig(:modelId, :options, :permissionMode) = config;
    _pick(
      runtime!.id,
      SessionConfig(modelId: modelId, options: options, permissionMode: permissionMode, planMode: true),
    );
  }

  /// 模型、选项和权限是对着某个 Agent 选的，一起记住。
  void _pick(String? runtimeId, SessionConfig? config) {
    _runtimeId = runtimeId;
    _config = config;
    notifyListeners();
  }

  /// 读取 Agent 列表，并等还在检测的出结果。打开新建页时读，之后每次重连也读。
  ///
  /// [recheck] 为 true 时让电脑重新检测不能用的 Agent，用户可能刚装好或登录。
  Future<void> load({bool recheck = false}) async {
    _loaded = true;
    try {
      runtimes = (await _computer.client.request<ListRuntimesResult>(const ListRuntimes())).runtimes;
      loadError = null;
      // 选好的 Agent 刚刚不能用了，模型和权限也一起作废。
      if (_runtimeId != null && runtime?.id != _runtimeId) _pick(null, null);
      for (final runtime in runtimes!) {
        if (_checking(runtime) || (recheck && !usable(runtime))) unawaited(_check(runtime.id));
      }
    } on Disconnected {
      return;
    } on Exception catch (error) {
      loadError = error;
    }
    notifyListeners();
  }

  /// 电脑推送了 Agent 的变化，如刚勾选了常用模型。
  void updated(Runtime next) {
    if (runtimes case final all?) {
      runtimes = [for (final item in all) item.id == next.id ? next : item];
      notifyListeners();
    }
  }

  /// 已经在检测时，电脑会等那一次的结果。
  Future<void> _check(String id) async {
    try {
      final next = await _computer.client.request<Runtime>(RefreshRuntime(runtimeId: id));
      runtimes = [for (final item in runtimes!) item.id == id ? next : item];
      notifyListeners();
    } on Disconnected {
      // 重连后会重新读取。
    } on Exception catch (error) {
      debugPrint('检测 Agent 失败 $id: $error');
    }
  }

  /// 电脑重新连上后调用。
  void connected() {
    if (_loaded) unawaited(load());
    _reconnected?.complete();
    _reconnected = null;
  }

  /// 建好会话并发出第一条消息。没建成时文字留在 [text]，建成后就算没发出去也在会话的输入框里。
  ///
  /// [group] 是建好后加入的对话分组。
  Future<Session?> start({Group? group}) {
    starting ??= _start(group);
    notifyListeners();
    return starting!;
  }

  Future<Session?> _start(Group? group) async {
    final message = (text: text.text.trim(), partners: text.partners);
    final config = this.config;
    final command = CreateSession(
      projectId: project!.id,
      runtimeId: runtime!.id,
      config: config.toJson().isEmpty ? null : config,
    );
    // 断线后用同一个请求 ID 核对，电脑不会建两次。
    final requestId = newRequestId();
    failure = null;
    Session? session;
    while (session == null) {
      try {
        session = await _computer.client.request<Session>(command, requestId: requestId);
      } on Disconnected {
        interrupted = true;
        notifyListeners();
        await (_reconnected = Completer()).future;
        interrupted = false;
        notifyListeners();
      } on Exception catch (error) {
        failure = error;
        starting = null;
        notifyListeners();
        // 可能是 Agent 刚退出登录，更新可选的 Agent。
        unawaited(load());
        return null;
      }
    }
    _computer.choices.remember(_computer.host.id, command.runtimeId, config);
    unawaited(_computer.conversation(session.id).sendFirst(message));
    if (group != null && _computer.organizable) {
      final join = UpdateSession(sessionId: session.id, group: Nullable(group));
      unawaited(
        _computer.client
            .request<Session>(join)
            .then<void>((_) {}, onError: (Object error) => debugPrint('加入分组失败: $error')),
      );
    }
    text.clear();
    starting = null;
    _pick(null, null);
    return session;
  }
}
