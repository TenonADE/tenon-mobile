import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'computer.dart';
import 'drafts.dart';
import 'message_input.dart';
import 'model_config.dart';
import 'todos.dart';
import 'uploads.dart';

/// 在一台电脑上新建任务：第一条消息、各项选择，以及创建途中断线后的核对。
///
/// 没选过的 Agent、模型、深度和权限沿用这台设备上次用的，见 `LastChoices`。
class NewTask extends ChangeNotifier {
  NewTask(this._computer, Drafts drafts, String key, {this.parent}) : text = drafts.controller(_computer.host.id, key) {
    drafts.bindUploads(uploads, drafts.box(_computer.host.id, key));
  }

  final Computer _computer;
  // 主对话归档后不在列表里，仍保留打开草稿时的配置。
  final Session? parent;

  Session? get main => parent == null ? null : _computer.find(parent!.id, on: _computer)?.session ?? parent;

  /// 查文件和命令用的项目，话题和主对话相同。
  String? get projectId => main == null ? project?.id : main!.projectId;

  bool get supportsTopic => _computer.client.supports((f) => f.topics);

  /// 第一条消息。会话建好后转到会话的输入框，由会话发出。
  final MessageInput text;

  /// 随第一条消息发出的照片和文件，选好就开始传。
  late final uploads = Uploads(_computer.client)..addListener(notifyListeners);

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

  /// 原创建请求需要的能力，换途径后仍要核对。
  bool _remoteSent = false;

  /// 连上了，但走的是基础中继，核对不了用其他电脑上的 Agent 的新对话。
  bool get awaitingRemote => interrupted && _remoteSent && !_computer.supportsRemotes;

  bool _loaded = false;

  /// 等着核对。
  Completer<void>? _recheck;

  String? _projectId;
  SessionWorktreeOptions? _worktree;

  SessionWorktreeOptions? get worktree => _worktree;

  /// 选了“无项目”，在电脑上单独的空文件夹里聊。
  bool scratch = false;

  String? _runtimeId;
  String? _peerId;

  /// 上次用的远端 Agent，现在能用才选它。话题跟着主对话，不用它。
  /// 写了内容后就固定下来，之后连不上也不会悄悄换成本机的。
  RemoteRuntime? get _lastRemote {
    if (main != null) return null;
    final host = _computer.host.id;
    final peer = _computer.choices.peerOf(host);
    if (peer == null) return null;
    final r = _computer.remoteAgent(peer, _computer.choices.runtimeOf(host)!);
    if (!_computer.canRun(r)) return null;
    if (written) {
      _runtimeId = r!.runtime.id;
      _peerId = peer;
    }
    return r;
  }

  RemoteTarget? get remote {
    final peer = _runtimeId == null ? _lastRemote?.peerId : _peerId;
    return peer == null ? null : RemoteTarget(peerId: peer);
  }

  SessionConfig? _config;
  bool _unattended = false;

  String? get remoteName => remote == null ? null : _computer.remoteName(remote!.peerId);

  List<Project> get projects => [
    for (final project in _computer.projects)
      if (project.kind != ProjectKind.scratch) project,
  ];

  /// 选了“无项目”，或电脑上没有项目时为 null。
  Project? get project {
    if (scratch) return null;
    final selected = projects.where((item) => item.id == _projectId).firstOrNull;
    // 工作树选项属于原项目，项目消失时不能改在另一仓库创建。
    return selected ?? (_worktree == null && text.card == null ? projects.firstOrNull : null);
  }

  static bool usable(Runtime runtime) => (runtime.discoveryStatus ?? .ready) == .ready;

  static bool _checking(Runtime runtime) => runtime.discoveryStatus == .discovering;

  /// 还有 Agent 在检测，结果出来前可能定不下默认用哪个。
  bool get checking => runtimes?.any(_checking) ?? loadError == null;

  /// 依次取选好的、上次用的、第一个能用的。排在前面的还在检测时先不定，免得换来换去。
  Runtime? get runtime {
    if (_peerId case final peer?) {
      final r = _computer.remoteAgent(peer, _runtimeId!);
      if (_computer.buffering || _computer.refreshingRemotes) return r?.runtime;
      return _computer.canRun(r) ? r!.runtime : null;
    }
    if (_runtimeId == null) {
      final last = _lastRemote;
      if (last != null) return last.runtime;
    }
    final all = runtimes ?? const <Runtime>[];
    if (main case final parent?) {
      if (parent.remote case final remote?) return _computer.agent(parent.runtimeId, remote);
      return all.where((r) => r.id == (_runtimeId ?? parent.runtimeId) && usable(r)).firstOrNull;
    }
    final first = [
      for (final id in [
        _runtimeId,
        if (_computer.choices.peerOf(_computer.host.id) == null) _computer.choices.runtimeOf(_computer.host.id),
      ])
        ...all.where((item) => item.id == id),
      ...all,
    ].where((item) => usable(item) || _checking(item)).firstOrNull;
    return first != null && usable(first) ? first : null;
  }

  /// 话题沿用主对话，普通对话沿用这个 Agent 上次用的整套。
  SessionConfig get config => switch (runtime) {
    null => main?.config ?? const SessionConfig(),
    final runtime => switch (_config) {
      null when main != null => completeConfig(runtime, main!.config),
      null => _computer.choices.configOf(runtime, remote: remote),
      final picked => completeConfig(runtime, picked),
    },
  };

  /// 建好的对话开着自动批准。只管这一次，不记成上次的选择。
  bool get unattended => _unattended;

  set unattended(bool value) {
    _unattended = value;
    notifyListeners();
  }

  /// 普通会话、搭档、文字附件和只剩 ID 的文件仍留在原电脑。
  void moveDraftTo(NewTask to) {
    if (to.written ||
        starting != null ||
        to.starting != null ||
        text.partners.isNotEmpty ||
        text.mentions.any((m) => m.kind == null) ||
        uploads.files.any((f) => f.isText || f.bytes.isEmpty)) {
      return;
    }
    to.text.setDraft((
      text: text.text,
      partners: const [],
      mentions: [
        for (final m in text.mentions)
          m.deviceId != null ? m : _computer.resource(m.kind!, m.id, m.title, pinned: m.pinned),
      ],
    ));
    for (final file in uploads.files) {
      to.uploads.add(UploadFile(file.name, file.bytes));
    }
    to.unattended = unattended;
    if (text.card != null) {
      to.pickProject(sameProject(_computer, projectId, to._computer));
    } else if (scratch) {
      to.pickProject(null);
    }
    unattended = false;
    text.clear();
    uploads.clear();
  }

  void attach(SessionMention ref, String? projectId, {String? prompt}) {
    if (starting != null) return;
    if (ref.pinned) {
      text.pin(ref);
      if (prompt != null && !text.text.endsWith(prompt)) {
        text.text = [if (text.text.trim().isNotEmpty) text.text, prompt].join('\n');
      }
    } else if (!written && prompt != null) {
      // 做成页面只预填普通 @ 引用，用户删掉后重新打开草稿也不补回。
      text.setDraft((text: '@${ref.title} $prompt', partners: const [], mentions: [ref.at(0)]));
    }
    pickProject(projectId);
  }

  /// 写了话、选了照片和文件或挂了工作台卡片。
  bool get written => text.card != null || text.text.trim().isNotEmpty || uploads.files.isNotEmpty;

  /// 都定下来了，可以创建。
  bool get ready =>
      _computer.usable &&
      (_peerId == null || !_computer.refreshingRemotes) &&
      starting == null &&
      (main == null ? scratch || project != null : supportsTopic && !main!.readOnly) &&
      (runtime != null || main?.remote != null) &&
      text.canSubmit(uploads.files.isNotEmpty) &&
      !isLongText(text.text) &&
      text.supported(_computer.client, _computer.host.deviceId) &&
      _computer.resourceIssue(text.mentions) == null &&
      _computer.canStartCard(text.card) &&
      uploads.ready;

  /// [id] 为 null 时是“无项目”。
  void pickProject(String? id, {SessionWorktreeOptions? worktree}) {
    _worktree = id != null && parent == null ? worktree : null;
    _projectId = id;
    scratch = id == null;
    notifyListeners();
  }

  /// 换 Agent 后用它上次的那一套。话题沿用主对话的权限，不支持时留空。
  void pickRuntime(String id, [RemoteTarget? target]) {
    if (id == runtime?.id && target?.peerId == remote?.peerId) return;
    if (main case final parent?) {
      final next = runtimes!.firstWhere((r) => r.id == id);
      final SessionConfig(:permissionMode, :planMode) = parent.config;
      final config = _computer.choices.modelOf(next, permissionMode: carryMode(next, permissionMode));
      _pick(id, null, next.capabilities.planMode && planMode == true ? withPlan(config) : config);
    } else {
      _pick(id, target?.peerId, null);
    }
  }

  void configure(SessionConfig config) => _pick(runtime!.id, remote?.peerId, config);

  void _pick(String? runtimeId, String? peerId, SessionConfig? config) {
    _runtimeId = runtimeId;
    _peerId = peerId;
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
      if (_peerId == null && _runtimeId != null && runtime?.id != _runtimeId) _pick(null, null, null);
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
    if (_loaded && (identical(this, _computer.newTask) || hasListeners)) unawaited(load());
    confirm();
  }

  /// 重新连上或换了途径后，核对断线时正在创建的对话。
  void confirm() {
    if ((!_remoteSent || _computer.supportsRemotes) && (main == null || supportsTopic)) {
      _recheck?.complete();
      _recheck = null;
    }
  }

  /// 建好会话并发出第一条消息。没建成时内容留在这里，建成后就算没发出去也在会话的输入框里。
  ///
  /// [group] 是建好后加入的对话分组。
  Future<Session?> start({Group? group}) {
    if (starting == null && !ready) return Future.value();
    starting ??= _start(group);
    notifyListeners();
    return starting!;
  }

  Future<Session?> _start(Group? group) async {
    final branch = worktree?.branchName?.trim();
    final message = text.trimmed;
    final files = [...uploads.files];
    final config = this.config;
    final command = switch (main) {
      final parent? => OpenTopic(
        sessionId: parent.id,
        runtimeId: parent.remote == null ? runtime!.id : null,
        config: config,
      ),
      null => CreateSession(
        projectId: project?.id,
        worktree: worktree == null
            ? null
            : SessionWorktreeOptions(
                baseBranch: worktree!.baseBranch,
                branchName: branch == null || branch.isEmpty ? null : branch,
              ),
        runtimeId: runtime!.id,
        remote: remote,
        config: config.toJson().isEmpty ? null : config,
        unattended: unattended ? true : null,
      ),
    };
    // 断线后用同一个请求 ID 核对，电脑不会建两次。
    final requestId = newRequestId();
    failure = null;
    _remoteSent = command is CreateSession && command.remote != null;
    Session? session;
    while (session == null) {
      try {
        session = await _computer.client.request<Session>(command, requestId: requestId);
      } on Disconnected {
        interrupted = true;
        notifyListeners();
        await (_recheck = Completer()).future;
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
    if (command is CreateSession) {
      _computer.choices.remember(_computer.host.id, command.runtimeId, config, remote: command.remote);
    }
    text.clear();
    uploads.clear([for (final file in files) file.id]);
    unawaited(_computer.conversation(session.id).sendFirst(message, files));
    if (group != null && _computer.organizable) {
      final join = UpdateSession(sessionId: session.id, group: Nullable(group));
      unawaited(
        _computer.client
            .request<Session>(join)
            .then<void>((_) {}, onError: (Object error) => debugPrint('加入分组失败: $error')),
      );
    }
    starting = null;
    _unattended = false;
    _worktree = null;
    _pick(null, null, null);
    return session;
  }
}
