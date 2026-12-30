import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/connection.dart';
import '../connection/daemon_client.dart';
import '../connection/dial.dart' as net;
import '../connection/direct_assist.dart';
import '../connection/identity.dart';
import '../connection/webrtc.dart';
import 'artifact_files.dart';
import 'content_cache.dart';
import 'conversation.dart';
import 'domo_board.dart';
import 'drafts.dart';
import 'last_choices.dart';
import 'message_input.dart';
import 'new_task.dart';
import 'seen.dart';
import 'usage.dart';
import 'vault.dart';
import 'web_page.dart';

class ResourceIssue implements Exception {
  const ResourceIssue(this.code, this.name, [this.target]);
  final String code;
  final String? name;
  final String? target;
}

enum CheckPath { direct, tailscale, assist, relay }

/// 一台已配对的电脑：连接状态、项目和会话列表。断线时保留上次的列表。
class Computer extends ChangeNotifier {
  Computer(
    this.host,
    this._identity,
    this._drafts,
    this._seen,
    this.choices,
    this.cache, {
    required this.onHostChanged,
    required this.all,
  }) {
    client = DaemonClient(
      dial: (transport, cancelled) {
        Future<net.Link> dial(List<String> addresses, HostRelay? relay) async {
          final (_, link) = await net.dial(
            addresses,
            () => _identity.reconnect(host.deviceId, host.publicKey),
            relay: relay,
            cancelled: cancelled,
          );
          return link;
        }

        return switch (transport) {
          net.Transport.direct => !canDialLan || host.addresses.isEmpty ? null : dial(host.addresses, null),
          net.Transport.webrtc => switch (host.relay) {
            null => null,
            final relay => _negotiations.run(cancelled, () {
              reconnect() => _identity.reconnect(host.deviceId, host.publicKey);
              if (client.transport == net.Transport.relay && !client.supports((f) => f.relayService)) {
                // 老版电脑只支持在已建立的加密业务通道里协商升级。
                if (!client.supports((f) => f.directChannel)) throw const WebRtcUnsupported();
                return dialWebRtc(
                  reconnect,
                  stunUrl: relay.url,
                  stunAddress: relay.stunAddress,
                  exchange: client.openDirectChannel,
                  cancelled: cancelled,
                );
              }
              return dialRelayDirect(reconnect, relay, cancelled);
            }),
          },
          net.Transport.assist => switch (host.assist) {
            null => null,
            final route => _negotiations.run(
              cancelled,
              () => dialAssisted(
                () => _identity.reconnect(host.deviceId, host.publicKey),
                route,
                cancelled,
                waitForDirect: host.addresses.isNotEmpty || host.relay != null,
              ),
            ),
          },
          net.Transport.relay => host.relay == null ? null : dial(const [], host.relay),
        };
      },
      onStatus: _onStatus,
      onDevice: (device) {
        _setDevice(device);
        notifyListeners();
      },
      onListChanged: (list) => switch (list) {
        ListChangedList.projects => _projects.run(),
        ListChangedList.sessions => _sessions.run(),
        ListChangedList.remoteRuntimes => loadRemotes(),
      },
      onSessionsDeleted: _onSessionsDeleted,
      onActivities: (activities) {
        cache.changed();
        for (final activity in activities) {
          _activities[activity.sessionId] = activity;
        }
        notifyListeners();
      },
      onRoutes: _onRoutes,
      onRuntimeUpdated: _onRuntimeUpdated,
      onPartners: _setPartners,
      onArtifact: applyArtifact,
      onTodo: (update) {
        if (todosEnabled) _put(_todos, update.todoId, update.todo);
      },
      onNote: (update) {
        if (todosEnabled) _put(_notes, update.noteId, update.note);
      },
      onPlugin: (update) {
        final wasEnabled = plugin('workbench')?.enabled;
        cache.changed();
        plugins = [
          for (final p in plugins)
            if (p.manifest.id != update.pluginId) p,
          ?update.plugin,
        ];
        if (update.pluginId == 'workbench' && wasEnabled != update.plugin?.enabled) _syncWorkbench();
        notifyListeners();
      },
    );
    cache.snapshot = _snapshot;
  }

  final ContentCache cache;
  bool _cachedProjects = false;
  Map<String, ActivitySummary>? _cachedActivities;
  bool get _cachedSessions => _cachedActivities != null;
  Set<String> _coordinators = const {};
  bool cached(UpdateGroupList list) => list == UpdateGroupList.projects ? _cachedProjects : _cachedSessions;

  Future<void> start() async {
    final saved = await cache.read();
    if (saved != null) {
      _cachedProjects = true;
      projects = saved.projects;
      if (saved.todos case final list?) {
        canRecordTodo = true;
        todos.addEntries(list.map((t) => MapEntry(t.id, t)));
      }
      if (saved.notes case final list?) {
        notes.addEntries(list.map((n) => MapEntry(n.id, n)));
      }
      if (saved.artifacts case final list?) {
        hasArtifactList = true;
        _artifacts.addEntries(list.map((a) => MapEntry(a.id, a)));
      }
      sessions = saved.chats.sessions;
      _cachedActivities = {
        for (final activity in saved.chats.activities ?? const <ActivitySummary>[]) activity.sessionId: activity,
      };
      harnesses = saved.harnesses;
      _coordinators = saved.coordinators;
    }
    client.start();
  }

  List<Session>? _listed;
  final _byId = <String, Session>{};

  /// 还没读到过列表时为 null。缓存和实时列表共用索引，逐行判断已读时不用反复遍历。
  List<Session>? get sessions => _listed;
  set sessions(List<Session>? value) {
    _listed = value;
    _byId.clear();
    _subagents = {};
    for (final session in value ?? const <Session>[]) {
      _byId[session.id] = session;
      if (session.parentSessionId case final parent?) (_subagents[parent] ??= []).add(session.id);
    }
  }

  Map<String, Object?> _snapshot() {
    final chats = sessions;
    if (chats == null) return {};
    final listed = {for (final session in chats) session.id: session};
    final pages = <Snapshot>[];
    for (final id in cache.pages.keys) {
      final session = listed[id];
      if (session == null || session.archived == true) continue;
      final page = _conversations[id]?.recentPage?.recent(session, DaemonClient.pageSize) ?? cache.pages[id];
      if (page != null) pages.add(page);
    }
    return {
      'projects': projects,
      if (canRecordTodo) 'todos': todos.values.toList(),
      if (canRecordTodo) 'notes': notes.values.toList(),
      if (hasArtifactList) 'artifacts': artifacts.toList(),
      'chats': ListSessionsResult(sessions: chats, activities: [for (final session in chats) ?activityOf(session.id)]),
      'harnesses': harnesses,
      'coordinators': [
        ..._coordinators,
        for (final p in plugins)
          if (p.manifest.contributes.coordinator == true) p.manifest.id,
      ],
      'pages': pages,
    };
  }

  PairedHost host;
  final Identity _identity;
  final _negotiations = DirectNegotiations();

  bool get viaTailscale =>
      client.transport == net.Transport.direct && client.address != null && client.address == host.tailscaleAddress;

  /// 只拨指定路径，用已保存的公钥单独握手。测试连接不订阅事件，也不接替正在使用的业务连接。
  Future<bool> checkPath(CheckPath path, {Future<void>? cancelled}) async {
    final target = host;
    final addresses = switch (path) {
      CheckPath.direct => target.addresses,
      CheckPath.tailscale => [if (target.addresses.contains(target.tailscaleAddress)) ?target.tailscaleAddress],
      CheckPath.relay || CheckPath.assist => const <String>[],
    };
    final relay = path == CheckPath.relay ? target.relay : null;
    final assist = path == CheckPath.assist ? target.assist : null;
    if (addresses.isEmpty && relay == null && assist == null) return false;
    try {
      reconnect() => _identity.reconnect(target.deviceId, target.publicKey);
      final stop = cancelled ?? Completer<void>().future;
      final link = assist == null
          ? (await net.dial(addresses, reconnect, relay: relay, cancelled: cancelled)).$2
          : await _negotiations.run(stop, () => dialAssisted(reconnect, assist, stop));
      final transport = assist != null
          ? net.Transport.assist
          : relay == null
          ? net.Transport.direct
          : net.Transport.relay;
      final connection = await Connection.negotiate(link, transport, const PeerFeatures(relayService: true));
      connection.close();
      return true;
    } on Exception {
      return false;
    }
  }

  final Drafts _drafts;
  final Seen _seen;

  /// 这台设备上记的上次选择，各台电脑共用一份。
  final LastChoices choices;

  /// 电脑改了名称或地址，[host] 已更新，需要保存。
  final void Function() onHostChanged;

  /// 和这台手机配对的全部电脑，包括这一台。
  final Iterable<Computer> Function() all;

  /// 发命令、订阅会话都从这里走。
  late final DaemonClient client;

  ConnectionStatus status = ConnectionStatus.connecting;

  // 只在前台计时，重试和换网不能延长缓冲。
  Timer? _grace;
  bool _offline = false;
  bool get showOffline => blocked || _offline;
  bool get buffering => _grace != null;
  // 超时后要等新列表到达才恢复运行标记。
  bool _stale = false;
  bool get showRunning => !blocked && !_stale;

  void _updateGrace() {
    if (status == ConnectionStatus.open || blocked || client.paused) {
      _grace?.cancel();
      _grace = null;
      _offline = false;
    } else if (!_offline) {
      _grace ??= Timer(const Duration(seconds: 5), () {
        _grace = null;
        _offline = true;
        _stale = true;
        notifyListeners();
      });
    }
  }

  /// 手里的会话和活动是这次连上后读的。断线重连后，读到新列表前仍是上次的。
  bool live = false;
  List<Project> projects = const [];

  /// 用户给这台电脑选的图标。
  DisplayIcon? get icon => host.icon;

  /// 连上时读到的 Agent。
  List<Runtime> runtimes = const [];

  /// 由项目所在电脑汇总，不要求手机直接配对 Agent 所在的电脑。
  List<RemoteRuntime> remotes = const [];
  String? remoteError;
  int _remoteRead = 0;

  /// 重连时旧目录只供展示，等新目录返回再允许使用远端 Agent。
  bool refreshingRemotes = false;
  bool get supportsRemotes => usable && client.remoteRun;

  Future<void> loadRemotes() async {
    final read = ++_remoteRead;
    if (!supportsRemotes) return;
    try {
      final result = await client.request<RemoteRuntimes>(const ListRemoteRuntimes());
      if (read != _remoteRead) return;
      remotes = result.runtimes.where((r) => r.remoteExecution == true).toList();
      remoteError = null;
    } on Disconnected {
      return;
    } on Exception catch (error) {
      if (read != _remoteRead) return;
      remoteError = '$error';
    }
    refreshingRemotes = false;
    notifyListeners();
  }

  RemoteRuntime? remoteAgent(String peerId, String id) =>
      remotes.where((r) => r.peerId == peerId && r.runtime.id == id).firstOrNull;

  bool canRun(RemoteRuntime? r) =>
      supportsRemotes &&
      !refreshingRemotes &&
      remoteError == null &&
      r != null &&
      r.access == PeerAccess.full &&
      r.remoteExecutionEnabled == true &&
      NewTask.usable(r.runtime);

  Runtime? agent(String id, RemoteTarget? remote) => remote == null
      ? runtimeById(id)
      : remoteAgent(remote.peerId, id)?.runtime ?? peer(remote.peerId)?.runtimeById(id);

  String? remoteName(String peerId) => nameOf(peerId) ?? remotes.where((r) => r.peerId == peerId).firstOrNull?.name;

  /// 各 Agent 的名称，按 Runtime ID 查。
  Map<String, String> harnesses = const {};

  /// 这台电脑上的搭档，按创建顺序。为 null 表示还没读到，或电脑的版本太旧。
  List<Partner>? partners;

  List<PluginInfo> plugins = const [];
  String? pluginError;

  PluginInfo? plugin(String id) => plugins.where((p) => p.manifest.id == id).firstOrNull;

  /// 协调插件一直运行，项目和 Domo 只管理项目范围。
  List<PluginInfo> get builtinPlugins =>
      plugins.where((p) => p.builtin == true && p.manifest.contributes.coordinator != true).toList()
        ..sort((a, b) => a.manifest.id.compareTo(b.manifest.id));

  Future<void> setBuiltinEnabled(PluginInfo plugin, bool enabled) async {
    if (!builtinPlugins.contains(plugin) || client.ordinary || !client.supports((f) => f.builtinPlugins)) {
      throw const RequestFailed(CommandError(code: 'PeerUnsupported', message: 'builtinPlugins'));
    }
    await client.request<PluginInfo>(
      SetPluginEnabled(
        pluginId: plugin.manifest.id,
        enabled: enabled,
        // 旧版宿主还区分启动进程和注入所有对话，跟随这一个开关。
        autoBind: plugin.autoBind == null ? null : enabled,
      ),
    );
  }

  // 断线时保留上次开放的入口和列表。只有本次连接已核对开关后才能写入。
  bool canRecordTodo = false;
  bool hasArtifactList = false;
  bool _pluginsReady = false;
  bool get _workbench => _pluginsReady && !client.ordinary && plugin('workbench')?.enabled == true;
  bool get artifactsEnabled => _workbench && client.supports((f) => f.artifacts);
  bool get todosEnabled => _workbench && client.supports((f) => f.workbench);
  Computer? device(String? id) =>
      id == null || id == host.deviceId ? this : all().where((c) => c.host.deviceId == id).firstOrNull;

  SessionMention resource(String kind, String id, String title, {bool pinned = false}) =>
      SessionMention.resource(kind, id, title, deviceId: host.deviceId, deviceName: host.name, pinned: pinned);

  ResourceIssue? resourceIssue(Iterable<SessionMention> mentions) {
    for (final m in mentions) {
      if (m.kind == null) continue;
      final owner = device(m.deviceId);
      final remote = owner != this;
      final name = owner?.host.name ?? m.deviceName;
      if (owner?.outdated == true) return ResourceIssue('PeerUnsupported', remote ? name : null);
      if (owner == null || !owner.usable) return ResourceIssue('offline', remote ? name : null);
      if (client.ordinary || owner.client.ordinary) return const ResourceIssue('relay', null);
      if (remote && !client.resourceAccess) return ResourceIssue('PeerUnsupported', host.name);
      if (remote && !owner.client.resourceAccess || !owner.client.supportsResource(m.kind!)) {
        return ResourceIssue('PeerUnsupported', remote ? name : null);
      }
      if (!(m.artifact ? owner.artifactsEnabled : owner.todosEnabled)) {
        return ResourceIssue('PluginUnavailable', remote ? name : null);
      }
      final missing = switch (m.kind) {
        'todo' => !owner.loadingTodos && !owner.todosFailed && !owner.todos.containsKey(m.id),
        'note' => !owner.loadingNotes && !owner.notesFailed && !owner.notes.containsKey(m.id),
        'artifact' => !owner.loadingArtifacts && !owner.artifactsFailed && !owner._artifacts.containsKey(m.id),
        _ => false,
      };
      if (missing) return ResourceIssue('NotFound', name);
    }
    return null;
  }

  bool canStartCard(SessionMention? card) {
    if (card == null) return true;
    final owner = device(card.deviceId);
    return switch (card.kind) {
      'todo' => const {TodoStatus.pending, TodoStatus.inProgress}.contains(owner?.todos[card.id]?.status),
      'note' => owner?.notes.containsKey(card.id) == true,
      _ => true,
    };
  }

  ResourceIssue? resourceFailure(Iterable<SessionMention> mentions, ProtocolError? error) {
    if (error is! CommandError ||
        !const {
          'PeerNotLinked',
          'TargetOffline',
          'NotFound',
          'PluginUnavailable',
          'PeerUnsupported',
          'PermissionDenied',
        }.contains(error.code)) {
      return null;
    }
    final refs = mentions.where((m) => m.kind != null);
    if (refs.isEmpty) return null;
    final names = {
      for (final m in refs.where((m) => m.remoteFrom(host.deviceId))) device(m.deviceId)?.host.name ?? m.deviceName,
    };
    return ResourceIssue(error.code, names.isEmpty ? null : names.join(' / '), host.name);
  }

  Future<Map<SessionMention, ResourceSource>> grantResources(List<SessionMention> mentions) async {
    if (resourceIssue(mentions) case final issue?) throw issue;
    final sources = <SessionMention, ResourceSource>{};
    for (final m in mentions.where((m) => m.remoteFrom(host.deviceId))) {
      final owner = device(m.deviceId);
      if (owner == null) throw ResourceIssue('offline', m.deviceName);
      try {
        final result = await owner.client.request<ResourceGranted>(
          GrantResource(kind: ResourceKind.fromJson(m.kind), id: m.id, deviceId: host.deviceId),
        );
        if (result.source.deviceId != m.deviceId) throw const FormatException();
        sources[m] = result.source;
      } on Disconnected {
        throw ResourceIssue('offline', owner.host.name);
      } on RequestFailed catch (error) {
        throw resourceFailure([m], error.error) ?? ResourceIssue('failed', owner.host.name);
      } on FormatException {
        throw ResourceIssue('failed', owner.host.name);
      }
    }
    return sources;
  }

  void Function()? onTodosReady;

  void _syncWorkbench() {
    if (!_pluginsReady) return;
    canRecordTodo = todosEnabled;
    hasArtifactList = artifactsEnabled;
    if (!todosEnabled) {
      _todos.reset();
      _notes.reset();
      todos.clear();
      notes.clear();
    } else {
      unawaited(refreshTodos());
      unawaited(refreshNotes());
      onTodosReady?.call();
    }
    _syncArtifacts();
    // 对话和引用可能在不同电脑上，任一端就绪时检查等待中的队列。
    for (final c in all()) {
      for (final chat in c._conversations.values) {
        if (chat.box.items.any((item) => item.mentions.any((m) => m.kind != null && c.device(m.deviceId) == this))) {
          chat.pump();
        }
      }
    }
  }

  // 删除通知不区分撤销与其他设备的删除，只标记本端确认成功的操作。
  final undone = <(String, String, String)>{};

  final _todos = _WorkbenchList<TodoSummary>();
  final _notes = _WorkbenchList<NoteSummary>();
  Map<String, TodoSummary> get todos => _todos.items;
  Map<String, NoteSummary> get notes => _notes.items;
  bool get todosFailed => _todos.failed;
  bool get notesFailed => _notes.failed;
  bool get loadingTodos => _todos.changes != null;
  bool get loadingNotes => _notes.changes != null;

  void _put<T>(_WorkbenchList<T> list, String id, T? value) {
    list.changes?.add(id);
    if (value == null) {
      list.items.remove(id);
    } else {
      list.items[id] = value;
    }
    cache.changed();
    notifyListeners();
  }

  Future<void> refreshTodos() async {
    await _refresh(_todos, (cursor) async {
      final page = await client.request<TodoList>(ListTodos(cursor: cursor));
      return ({for (final t in page.todos) t.id: t}, page.nextCursor);
    });
    if (todosEnabled && !loadingTodos && !todosFailed) onTodosReady?.call();
  }

  Future<void> refreshNotes() => _refresh(_notes, (cursor) async {
    final page = await client.request<NoteList>(ListNotes(cursor: cursor));
    return ({for (final n in page.notes) n.id: n}, page.nextCursor);
  });

  Future<void> _refresh<T>(_WorkbenchList<T> list, Future<(Map<String, T>, String?)> Function(String?) load) async {
    if (!todosEnabled || list.changes != null) return;
    final changes = list.changes = <String>{};
    list.failed = false;
    notifyListeners();
    try {
      final listed = <String, T>{};
      String? cursor;
      do {
        final page = await load(cursor);
        if (list.changes != changes) return;
        listed.addAll(page.$1);
        cursor = page.$2;
      } while (cursor != null);
      // 保留翻页期间已应用的更新和删除，其他条目一次替换。
      list.items.removeWhere((id, _) => !changes.contains(id));
      listed.removeWhere((id, _) => changes.contains(id));
      list.items.addAll(listed);
      cache.changed();
    } on Exception {
      if (list.changes != changes) return;
      list.failed = true;
    }
    list.changes = null;
    notifyListeners();
  }

  Future<NoteSummary> writeNote(Command command) async {
    if (!todosEnabled) throw const Disconnected();
    final result = await client.request<NoteResult>(command);
    if (todosEnabled) _put(_notes, result.note.id, result.note);
    return result.note;
  }

  Future<void> deleteNote(String id) async {
    if (!todosEnabled) throw const Disconnected();
    await client.request<Ok>(DeleteNote(noteId: id));
    if (todosEnabled) _put(_notes, id, null);
  }

  Future<TodoSummary?> writeTodo(Command command) async {
    if (!todosEnabled) throw const Disconnected();
    if (command is DeleteTodo) {
      await client.request<Ok>(command);
      if (todosEnabled) _put(_todos, command.todoId, null);
      return null;
    } else {
      final result = await client.request<TodoResult>(command);
      if (todosEnabled) _put(_todos, result.todo.id, result.todo);
      return result.todo;
    }
  }

  ArtifactProblem? get snapshotProblem =>
      artifactProblem(status, client, snapshot: true) ?? (artifactsEnabled ? null : ArtifactProblem.disabled);

  final _artifacts = <String, ArtifactSummary>{};
  Iterable<ArtifactSummary> get artifacts => _artifacts.values;
  bool artifactsFailed = false;
  Map<String, ArtifactSummary?>? _duringLoad;
  bool get loadingArtifacts => _duringLoad != null;

  void _syncArtifacts() {
    if (!artifactsEnabled) {
      _duringLoad = null;
      _artifacts.clear();
      artifactsFailed = false;
    } else if (!loadingArtifacts) {
      unawaited(refreshArtifacts());
    }
  }

  void applyArtifact(ArtifactUpdated update) {
    if (update.artifact == null) clearArtifactSnapshots(client, update.artifactId);
    if (!artifactsEnabled) return;
    _duringLoad?[update.artifactId] = update.artifact;
    _putArtifact(update.artifactId, update.artifact);
    cache.changed();
    notifyListeners();
  }

  void _putArtifact(String id, ArtifactSummary? artifact) {
    if (artifact == null) {
      _artifacts.remove(id);
    } else {
      _artifacts[id] = artifact;
    }
  }

  Future<void> refreshArtifacts() async {
    if (!artifactsEnabled || loadingArtifacts) return;
    // 列表请求期间收到的推送优先，删除也不能被旧列表覆盖。
    final changes = _duringLoad = <String, ArtifactSummary?>{};
    artifactsFailed = false;
    notifyListeners();
    try {
      final list = await listArtifacts(client);
      if (_duringLoad != changes) return;
      _artifacts
        ..clear()
        ..addEntries(list.map((a) => MapEntry(a.id, a)));
      changes.forEach(_putArtifact);
      cache.changed();
    } on Exception {
      if (_duringLoad != changes) return;
      artifactsFailed = true;
    }
    _duringLoad = null;
    notifyListeners();
  }

  PluginInfo? get coordinator => plugins
      .where((p) => p.manifest.contributes.coordinator == true && p.enabled && p.status == PluginInfoStatus.running)
      .firstOrNull;

  /// 读取列表失败的原因。
  String? error;

  /// 各会话直属的子 Agent 会话。
  var _subagents = <String, List<String>>{};

  /// 各会话最近的活动摘要。可能有不在列表里的，只按 [sessions] 里的会话取用。
  final _activities = <String, ActivitySummary>{};

  /// 上传的头像，按图片 ID 查，和正在读取的图片 ID。
  final _avatars = <String, Uint8List>{};
  final _readingAvatars = <String>{};
  final _conversations = <String, Conversation>{};
  final _usages = <String, UsageHistory>{};
  final _boards = <String, DomoBoard>{};

  /// 新建页的状态。离开页面后仍保留。
  late final newTask = NewTask(this, _drafts, _newTask);
  static const _newTask = 'new';

  // 每个主对话有一份独立的新话题草稿。
  static const _topicPrefix = 'topic:';
  final _topics = <String, NewTask>{};
  NewTask newTopic(Session main) =>
      _topics[main.id] ??= NewTask(this, _drafts, '$_topicPrefix${main.id}', parent: main);

  // 从工作台打开的输入不能覆盖普通新对话里未发送的文字和附件。
  static const _resourcePrefix = 'workbench:';
  final _resourceTasks = <String, NewTask>{};
  NewTask resourceTask(SessionMention ref) {
    final key = ref.remoteFrom(host.deviceId)
        ? '$_resourcePrefix${jsonEncode([ref.deviceId, ref.kind, ref.id])}'
        : '$_resourcePrefix${ref.kind}:${ref.id}';
    return _resourceTasks[key] ??= NewTask(this, _drafts, key);
  }

  Iterable<NewTask> get _draftPages => [newTask, ..._topics.values, ..._resourceTasks.values];

  /// 关闭过上下文提醒的话题，本次打开应用期间不再提醒。
  final quietTopics = <String>{};
  final _branching = <String>{};
  final _deleted = StreamController<Set<String>>.broadcast();
  Stream<Set<String>> get deletedSessions => _deleted.stream;
  Completer<void>? _reconnected;

  /// 永久删除一个 Domo 及其名下话题和本机任务。
  Future<List<String>> deleteSession(String sessionId) async {
    final result = await client.request<SessionDeleted>(DeleteSession(sessionId: sessionId));
    _onSessionsDeleted(result.sessionIds);
    return result.sessionIds;
  }

  /// 收到删除响应或 SessionsDeleted 推送后，原子清理被删会话的所有本地缓存并通知页面切离。
  void _onSessionsDeleted(List<String> sessionIds) {
    if (sessionIds.isEmpty) return;
    final dropped = sessionIds.toSet();
    undone.removeWhere((key) => dropped.contains(key.$1));
    if (sessions case final list?) {
      final remaining = [
        for (final session in list)
          if (!dropped.contains(session.id)) session,
      ];
      sessions = remaining;
    }
    for (final id in dropped) {
      _activities.remove(id);
      _cachedActivities?.remove(id);
      cache.pages.remove(id);
      quietTopics.remove(id);
      _usages.remove(id);
      _topics.remove(id);
      final chat = _conversations.remove(id);
      if (chat != null) {
        chat.followQueue(listed: false);
        chat.close();
      }
    }
    _drafts.dropSessions(host.id, dropped, topicPrefix: _topicPrefix);
    cache.changed();
    notifyListeners();
    if (!_deleted.isClosed) _deleted.add(dropped);
  }

  bool branching(String id) => _branching.contains(id);

  /// 从回复分出对话，或接着旧话题开。原页关闭也要核对在途的创建。
  Future<Session?> branch(String id, Command command) async {
    if (!_branching.add(id)) return null;
    notifyListeners();
    final requestId = newRequestId();
    try {
      while (true) {
        if (command is! OpenTopic || client.supports((f) => f.topics)) {
          try {
            return await client.request<Session>(command, requestId: requestId);
          } on Disconnected {
            // 等连上支持原命令的电脑，用原请求 ID 核对。
          }
        }
        await (_reconnected ??= Completer()).future;
      }
    } finally {
      _branching.remove(id);
      notifyListeners();
    }
  }

  late final _projects = _Refresh(() async {
    projects = (await client.request<ListProjectsResult>(const ListProjects(subscribe: true))).projects;
    _cachedProjects = false;
    unawaited(_readAvatars());
  }, _onRefreshed);
  late final _sessions = _Refresh(() async {
    final result = await client.request<ListSessionsResult>(const ListSessions(subscribe: true));
    sessions = result.sessions;
    live = status == ConnectionStatus.open;
    _stale = !live;
    _cachedActivities = null;
    for (final session in result.sessions) {
      final id = session.id;
      if (_drafts.queued(host.id, id)) conversation(id);
      _conversations[id]?.settle(session);
    }
    // 会话归档或项目移除后停订，保留队列，重新列出后才推进。
    final listed = {for (final session in result.sessions) session.id};
    cache.pages.removeWhere((id, _) => !listed.contains(id));
    for (final entry in _conversations.entries) {
      entry.value.followQueue(listed: listed.contains(entry.key));
    }
    _conversations.removeWhere((id, conversation) => !listed.contains(id) && !conversation.inUse);
    _usages.removeWhere((id, _) => !listed.contains(id));
    _drafts.prune(
      host.id,
      (id) =>
          id == _newTask ||
          id.startsWith(_resourcePrefix) ||
          listed.contains(id) ||
          id.startsWith(_topicPrefix) && listed.contains(id.substring(_topicPrefix.length)),
    );
    if (reportsActivity) _seen.listed(host.id, [for (final id in listed) ?_activities[id]]);
    unawaited(_readAvatars());
  }, _onRefreshed);

  /// 这台电脑能提供活动摘要。旧版不能，要升级才能看到任务状态。
  bool get reportsActivity => client.supports((features) => features.sessionActivity);

  /// 电脑的 daemon 版本，握手后拿到，断线期间保留上次的值。
  String? get daemonVersion => client.daemonVersion;

  /// 这台电脑在线且支持导出最近 24 小时日志。
  bool get canExportLogs => status == ConnectionStatus.open && client.supports((features) => features.logExport);

  /// 连上了，但版本太旧，手机打不开它的任务。
  bool get outdated => status == ConnectionStatus.open && !client.supports((features) => features.snapshotPaging);

  /// 已连上，而且版本够新，取得到会话内容。
  bool get usable => status == ConnectionStatus.open && !outdated;

  /// 现在能改名和归档。
  bool get manageable => status == ConnectionStatus.open && client.supports((features) => features.sessionManagement);

  /// 现在能用三种置顶、稍后提醒和分组。旧版只有全局置顶，不能试发，它会返回成功但不保存。
  bool get organizable => manageable && client.supports((features) => features.sessionOrganization);

  /// 现在能浏览它的文件夹、添加项目。基础中继和旧版不行。
  bool get browsable => manageable && client.supports((features) => features.projectDirectories);

  bool get projectSetup =>
      browsable &&
      client.supports((f) => f.projectSetup) &&
      client.supports((f) => f.displaySettings) &&
      client.supports((f) => f.projectAvatars);

  /// CreateDirectory 的长度单位是 Unicode 码点。
  static bool validFolderName(String name) =>
      name.trim().isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !name.contains(RegExp(r'[/\\\x00]')) &&
      name.runes.length <= 255;

  /// 把一个文件夹添加为项目。已经添加过时返回现有的那个。
  Future<Project> addProject(String path, {ProjectSettings? settings}) async {
    if (settings != null && !projectSetup) throw const Disconnected();
    final project = await client.request<Project>(AddProject(path: path, settings: settings));
    if (projects.every((item) => item.id != project.id)) {
      projects = [...projects, project];
      notifyListeners();
    }
    return project;
  }

  /// 项目或对话的分组，几个成员同组时重复给出。
  Iterable<SavedGroup> groupsIn(UpdateGroupList list) => switch (list) {
    UpdateGroupList.projects => projects.map((project) => project.group),
    UpdateGroupList.sessions => (sessions ?? const <Session>[]).map((session) => session.group),
  }.nonNulls;

  /// 会话绑定了协调插件，是 Domo。
  bool coordinates(Session session) =>
      session.plugins?.any(
        (item) =>
            item.pluginId == 'super-agent' ||
            _coordinators.contains(item.pluginId) ||
            plugin(item.pluginId)?.manifest.contributes.coordinator == true,
      ) ??
      false;

  bool canOpenTopic(Session session) =>
      usable &&
      !session.readOnly &&
      session.topicOf == null &&
      coordinates(session) &&
      client.supports((f) => f.topics);

  /// 插件显示的名称，查不到时为 null。[language] 是界面语言。
  String? pluginName(String id, String language) => switch (plugin(id)?.manifest.name) {
    final Map<Object?, Object?> names => names[language] as String?,
    final name => name as String?,
  };

  /// 公钥是 [peerId] 的电脑，没和这台手机配对过时为 null。
  Computer? peer(String peerId) =>
      all().where((item) => base64Url.encode(item.host.publicKey).replaceAll('=', '') == peerId).firstOrNull;

  String? nameOf(String peerId) => peer(peerId)?.host.name;

  void refreshSessions() => _sessions.run();

  /// 按 ID 找列表里的对话和它所在的电脑，先找这一台。给了 [on] 时只在那一台上找。
  ({Computer computer, Session session})? find(String sessionId, {Computer? on}) {
    for (final computer in on == null ? {this, ...all()} : {on}) {
      final session = computer._byId[sessionId];
      if (session != null) return (computer: computer, session: session);
    }
    return null;
  }

  /// 还没读到列表，也没有失败。
  bool get loading => sessions == null && error == null && !blocked;

  /// 配对失效或版本不兼容，不会再自动重连，要用户处理。
  bool get blocked => status == ConnectionStatus.untrusted || status == ConnectionStatus.incompatible;

  /// 已连上，读取没有出错，也能提供任务状态。
  bool get healthy => status == ConnectionStatus.open && error == null && reportsActivity;

  /// 会话所在的分支。工作区游离在某次提交上时没有，不能把项目的分支当作它的。
  String? branchOf(Session session) => session.workspace == null
      ? projects.where((item) => item.id == session.projectId).firstOrNull?.repository?.branch
      : session.workspace!.branch;

  /// Domo 上传的头像，没有上传或还没读到时为 null。
  Uint8List? avatarOf(Session session) => switch (session.superAgentSettings?.avatar) {
    AvatarImage(:final id) => _avatars[id],
    _ => null,
  };

  /// 项目上传的头像，没有上传或还没读到时为 null。
  Uint8List? imageOf(Project? project) => switch (project?.avatar) {
    AvatarImage(:final id) => _avatars[id],
    _ => null,
  };

  /// 会话自身的活动摘要，不含子 Agent。断线期间是上次的，电脑不提供时为 null。
  ActivitySummary? activityOf(String sessionId) =>
      _cachedActivities?[sessionId] ?? (reportsActivity ? _activities[sessionId] : null);

  /// 这个会话或它的子 Agent 在等用户处理，子 Agent 可以有多层。
  bool waitingIn(String sessionId) =>
      (activityOf(sessionId)?.waitingCount ?? 0) > 0 || (_subagents[sessionId] ?? const []).any(waitingIn);

  /// 有共享位置就只看序号。没有时沿用本机记录，包括断线时显示的列表。
  bool unseen(String sessionId) {
    final activity = activityOf(sessionId);
    if (activity == null || activity.status == ExecutionStatus.running) return false;
    final read = _byId[sessionId]?.readSeq;
    return read == null ? !_seen.contains(host.id, activity) : (activity.endedSeq ?? 0) > read;
  }

  /// 用户看过会话并离开，到期的提醒不再需要。
  void leave(String sessionId) {
    if (_cachedSessions) return;
    final until = _byId[sessionId]?.snoozedUntil;
    if (until != null && until <= DateTime.now().millisecondsSinceEpoch && organizable) {
      // 没清掉时仍算到期，下次看过再清。
      client.request<Session>(UpdateSession(sessionId: sessionId, snoozedUntil: const Nullable(null))).ignore();
    }
  }

  bool get readSync => client.supports((f) => f.sessionManagement) && client.supports((f) => f.readSync);
  final _reading = <(String, int)>{};

  /// 只在向前推进时带上序号。电脑允许撤销，不能让迟到的摘要覆盖较新的已读位置。
  Nullable<int>? _advance(Session session, ActivitySummary? activity) {
    final seq = activity?.endedSeq;
    return readSync && seq != null && seq > (session.readSeq ?? 0) ? Nullable(seq) : null;
  }

  /// 用户看到了这个结果。失败时不改本机状态，下次看到再试。
  Future<bool> markSeen(ActivitySummary? activity) async {
    if (activity == null || _cachedSessions) return false;
    if (!readSync) {
      if (!_seen.contains(host.id, activity)) restoreSeen(activity);
      return true;
    }
    final id = activity.sessionId;
    final session = _byId[id];
    if (!live || session == null) return false;
    final read = _advance(session, activity);
    if (read == null) return true;
    final key = (id, activity.endedSeq!);
    if (!_reading.add(key)) return false;
    try {
      await _writeRead(session, UpdateSession(sessionId: id, readSeq: read));
      return true;
    } on Exception {
      return false;
    } finally {
      _reading.remove(key);
    }
  }

  /// 撤销归档时补回被列表清理的本机记录，不改共享位置。
  void restoreSeen(ActivitySummary activity) {
    _seen.add(host.id, activity);
    notifyListeners();
  }

  /// 手动标为已读，同时取消到期提醒。只为成功处理的对话返回撤销操作。
  Future<AsyncCallback?> markRead(String id) async {
    final session = _byId[id];
    if (!live || session == null || waitingIn(id)) return null;
    final activity = activityOf(id);
    final until = session.snoozedUntil;
    final due = until != null && until <= DateTime.now().millisecondsSinceEpoch;
    final read = _advance(session, activity);
    final local = !readSync && activity != null && unseen(id);
    if (read == null && !local && !due) return null;
    final key = (id, activity?.endedSeq ?? 0);
    if (!_reading.add(key)) return null;
    try {
      if (read != null || due) {
        await _writeRead(
          session,
          UpdateSession(sessionId: id, readSeq: read, snoozedUntil: due ? const Nullable(null) : null),
        );
      }
      final restore = local ? _seen.add(host.id, activity) : null;
      if (restore != null) notifyListeners();
      return () async {
        final current = _byId[id];
        if (current == null) return;
        // 撤销期间又有新的已读位置或提醒，不覆盖它。
        final reset = read != null && current.readSeq == read.value;
        final remind = due && current.snoozedUntil == null;
        if (reset || remind) {
          await _writeRead(
            current,
            UpdateSession(
              sessionId: id,
              readSeq: reset ? Nullable(session.readSeq) : null,
              snoozedUntil: remind ? Nullable(until) : null,
            ),
          );
        }
        if (restore != null) {
          restore();
          notifyListeners();
        }
      };
    } finally {
      _reading.remove(key);
    }
  }

  Future<void> _writeRead(Session before, UpdateSession command) async {
    final next = await client.request<Session>(command);
    // 列表推送可能比回复先到。只替换发命令时的旧行，不改变排序。
    if (_byId[before.id] != before) return;
    sessions = [for (final session in sessions!) session == before ? next : session];
    cache.changed();
    notifyListeners();
  }

  /// 从归档列表恢复时，归档前的结果不算新的。
  Future<void> restoreArchived(Session session, ActivitySummary? activity) async {
    await client.request<Session>(
      UpdateSession(sessionId: session.id, archived: false, readSeq: _advance(session, activity)),
    );
    if (!readSync) await markSeen(activity);
  }

  /// 轮次起止不触发列表更新，要从摘要里取。
  int activeAt(Session session) =>
      max(activityOf(session.id)?.updatedAt ?? 0, session.updatedAt ?? session.createdAt ?? 0);

  /// 重新配对后换用新的地址和名称，立即重连。
  void repaired(PairedHost next) {
    host = next;
    client.reconnect();
  }

  /// 会话页的状态。离开页面后仍保留，没发出去的内容不会丢。
  Conversation? openConversation(String sessionId) => _conversations[sessionId];

  DomoBoard board(String sessionId) => _boards[sessionId] ??= DomoBoard(this, sessionId);

  Conversation conversation(String sessionId) => _conversations[sessionId] ??= Conversation(
    client,
    sessionId,
    draft: _drafts.controller(host.id, sessionId),
    computer: this,
    drafts: _drafts,
    onConfigured: (config) => _remember(sessionId, config),
  );

  /// 会话的模型请求，读过的留着，再打开时先显示。
  UsageHistory usageOf(String sessionId) => _usages[sessionId] ??= UsageHistory(client, sessionId);

  /// 普通对话里改了模型或权限，新对话也跟着用。话题、派出的任务和 Domo 不算。
  void _remember(String sessionId, SessionConfig config) {
    final session = _byId[sessionId];
    if (session == null || session.kind == SessionKind.subagent || coordinates(session)) return;
    if (session.topicOf != null || session.delegatedFrom != null) return;
    choices.remember(host.id, session.runtimeId, config, remote: session.remote);
  }

  /// 开关自动批准。打开后电脑立即批准正在等的请求。
  Future<void> setUnattended(String sessionId, bool enabled) async {
    final next = await client.request<Session>(SetUnattended(sessionId: sessionId, enabled: enabled));
    sessions = [for (final session in sessions ?? const <Session>[]) session.id == sessionId ? next : session];
    notifyListeners();
  }

  GitDrafts? gitDrafts(String id) => _drafts.gitDrafts(host.id, id);

  void saveGitDrafts(String id, String repo, Map<String, String> drafts) =>
      _drafts.saveGitDrafts(host.id, id, repo, drafts);

  Draft? draftOf(String sessionId) => _drafts.of(host.id, sessionId);

  /// 归档后又撤销，没发出去的话放回输入框。
  void restoreDraft(String sessionId, Draft draft) {
    _drafts.restore(host.id, sessionId, draft);
    if (!(_conversations[sessionId]?.inUse ?? false)) _conversations.remove(sessionId);
  }

  void pause() {
    unawaited(cache.flush());
    client.pause();
    _updateGrace();
  }

  void resume() {
    client.resume();
    _updateGrace();
    notifyListeners();
    for (final chat in _conversations.values) {
      chat.pump();
    }
  }

  @override
  void dispose() {
    _grace?.cancel();
    _duringLoad = null;
    _todos.reset();
    _notes.reset();
    _pluginsReady = false;
    cache.close();
    live = false;
    for (final chat in _conversations.values) {
      chat.followQueue(listed: false);
    }
    client.close();
    unawaited(_deleted.close());
    super.dispose();
  }

  /// 用电脑推送的地址整体替换，规则见 `../protocol/docs/connection.md` 的“更新主机地址”。
  void _onRoutes(HostRoutes routes) {
    final HostRoutes(:addresses, :relay) = routes;
    final assist =
        client.supports((f) => f.directAssist) &&
            client.supports((f) => f.directChannel) &&
            client.supports((f) => f.hostRoutes)
        ? routes.assist
        : null;
    // 没有任何路由时保留最后能用的直连地址，但官方路由只要撤回就必须清掉。
    final empty = addresses.isEmpty && relay == null && assist == null;
    if (empty && host.assist == null && host.tailscaleAddress == null) return;
    if (host.assist?.routeId != assist?.routeId) client.cancelAssist();
    final before = host.addresses.toSet();
    // 正在用的地址电脑不一定知道，例如经过端口转发。
    host = host.moved(
      {...addresses, if (empty) ...before, ?client.address}.toList(),
      empty ? host.relay : relay,
      assist: assist,
      tailscaleAddress: addresses.contains(routes.tailscaleAddress) ? routes.tailscaleAddress : null,
    );
    onHostChanged();
    if (!setEquals(before, host.addresses.toSet())) client.addressesChanged();
    notifyListeners();
  }

  void _setDevice(Device device) {
    if (device.name == host.name && mapEquals(device.icon?.toJson(), icon?.toJson())) return;
    host = host.renamed(device.name, icon: Nullable(device.icon));
    onHostChanged();
  }

  void _onStatus(ConnectionStatus next, Device? device) {
    // 换了途径，请求没有中断，只有按连接订阅的列表要重读。
    final switched = status == ConnectionStatus.open && next == ConnectionStatus.open;
    status = next;
    _duringLoad = null;
    _pluginsReady = false;
    _todos.reset();
    _notes.reset();
    artifactsFailed = false;
    _remoteRead++;
    if (next != ConnectionStatus.open) live = false;
    _updateGrace();
    if (device != null) _setDevice(device);
    if (next == ConnectionStatus.open) {
      // 先于会话列表，免得 Domo 先当成普通任务显示。
      if (!switched || client.supports((f) => f.plugins)) unawaited(_readPlugins());
      // 按连接订阅的 Agent 目录在切换连接途径后也必须重新订阅，才能继续收到 RuntimeUpdated。
      unawaited(_readRuntimes());
      refreshingRemotes = supportsRemotes;
      if (!refreshingRemotes) remotes = const [];
      remoteError = null;
      unawaited(loadRemotes());
      unawaited(_readPartners());
      _projects.run();
      _sessions.run();
      if (!switched) {
        for (final conversation in _conversations.values) {
          conversation.confirm();
        }
      }
      _reconnected?.complete();
      _reconnected = null;
      for (final draft in _draftPages) {
        switched ? draft.confirm() : draft.connected();
        unawaited(draft.uploads.resume());
      }
      // 从基础中继升级时，带附件的待确认消息也能重新核对。
      for (final conversation in _conversations.values) {
        if (switched && conversation.interrupted && conversation.uploads.supported) {
          unawaited(conversation.confirm());
        }
        unawaited(conversation.uploads.resume());
      }
    }
    notifyListeners();
  }

  /// 与面板共用同一份订阅，连接关闭时释放。
  Future<void> _readPlugins() async {
    if (!client.supports((f) => f.plugins)) return;
    final transport = client.transport;
    try {
      final result = await (client.panels?.watch() ?? client.request<PluginList>(const ListPlugins(subscribe: true)));
      if (client.transport != transport) return;
      _coordinators = const {};
      plugins = result.plugins;
      _pluginsReady = true;
      _syncWorkbench();
      cache.changed();
      pluginError = null;
    } on Disconnected {
      return;
    } on Exception catch (error) {
      pluginError = '$error';
    }
    notifyListeners();
  }

  /// 写命令的回复先更新当前列表，随后仍按列表推送同步。
  void putSession(Session next) {
    cache.changed();
    sessions = [
      next,
      for (final s in sessions ?? const <Session>[])
        if (s.id != next.id) s,
    ];
    unawaited(_readAvatars());
    notifyListeners();
  }

  /// 订阅并读取 Agent 列表。切换连接途径时也需在新连接上重新订阅。
  Future<void> _readRuntimes() async {
    try {
      final result = await client.request<ListRuntimesResult>(const ListRuntimes(subscribe: true));
      runtimes = result.runtimes;
      cache.changed();
      harnesses = {for (final Runtime(:id, :harness) in runtimes) id: harness};
      notifyListeners();
    } on Disconnected {
      // 重连后会重新读取。
    } on Exception catch (error) {
      debugPrint('读取 Agent 失败: $error');
    }
  }

  /// 读取搭档。之后的变化由电脑推送。
  Future<void> _readPartners() async {
    if (!client.supports((features) => features.partners)) {
      partners = null;
      return;
    }
    try {
      await _requestPartners(const ListPartners());
    } on Disconnected {
      // 重连后会重新读取。
    } on Exception catch (error) {
      debugPrint('读取搭档失败: $error');
    }
  }

  /// 新建搭档，ID 已存在时整体替换。
  Future<void> savePartner(Partner partner) => _requestPartners(SavePartner(partner: partner));

  Future<void> removePartner(String id) => _requestPartners(RemovePartner(partnerId: id));

  Future<void> _requestPartners(Command command) async =>
      _setPartners((await client.request<PartnerList>(command)).partners);

  void _setPartners(List<Partner> next) {
    partners = next;
    notifyListeners();
  }

  /// 按 ID 查当前已缓存的 Agent。
  Runtime? runtimeById(String id) => runtimes.where((item) => item.id == id).firstOrNull;

  /// 刷新单个 Agent 的探测状态，并同步本地列表。
  Future<Runtime> refreshRuntime(String runtimeId) async {
    final next = await client.request<Runtime>(RefreshRuntime(runtimeId: runtimeId));
    _upsertRuntime(next);
    return next;
  }

  /// 刷新这台电脑上全部 Agent 的探测状态。列表为空时先重新读取目录，再逐项刷新探测。
  Future<void> refreshAllRuntimes() async {
    if (runtimes.isEmpty) {
      final result = await client.request<ListRuntimesResult>(const ListRuntimes(subscribe: true));
      runtimes = result.runtimes;
      cache.changed();
      harnesses = {for (final Runtime(:id, :harness) in runtimes) id: harness};
      notifyListeners();
    }
    if (runtimes.isEmpty) return;
    Object? firstError;
    await Future.wait([
      for (final runtime in runtimes)
        refreshRuntime(runtime.id).then<void>(
          (_) {},
          onError: (Object error) {
            firstError ??= error;
          },
        ),
    ]);
    if (firstError case final Object error) throw error;
  }

  /// 现在能勾选常用模型，勾选存在电脑上。
  bool get favoring => status == ConnectionStatus.open && client.supports((features) => features.favoriteModels);

  Future<void> setFavoriteModels(String runtimeId, List<String> modelIds) async =>
      _upsertRuntime(await client.request<Runtime>(SetFavoriteModels(runtimeId: runtimeId, modelIds: modelIds)));

  /// 主动刷新单个 Agent 的额度。
  Future<Runtime> refreshQuota(String runtimeId) async {
    final next = await client.request<Runtime>(RefreshQuota(runtimeId: runtimeId));
    _upsertRuntime(next);
    return next;
  }

  /// 检查单个 Agent 的 CLI 更新（必须由用户点击触发）。
  Future<RuntimeUpdateInfo> checkRuntimeUpdate(String runtimeId) =>
      client.request<RuntimeUpdateInfo>(CheckRuntimeUpdate(runtimeId: runtimeId));

  /// 更新单个 Agent 的 CLI，并同步本地列表。
  Future<Runtime> updateRuntime(String runtimeId) async {
    final next = await client.request<Runtime>(UpdateRuntime(runtimeId: runtimeId));
    _upsertRuntime(next);
    return next;
  }

  void _onRuntimeUpdated(Runtime next) => _upsertRuntime(next);

  void _upsertRuntime(Runtime next) {
    cache.changed();
    final index = runtimes.indexWhere((item) => item.id == next.id);
    runtimes = index == -1 ? [...runtimes, next] : [for (final (i, item) in runtimes.indexed) i == index ? next : item];
    harnesses = {for (final Runtime(:id, :harness) in runtimes) id: harness};
    for (final draft in _draftPages) {
      draft.updated(next);
    }
    notifyListeners();
  }

  /// 读取两个列表里还没有的头像图片，删掉不再用的。没读到的下次读列表时再读。
  Future<void> _readAvatars() async {
    final used = <String, Command>{
      if (!client.ordinary && client.supports((features) => features.sessionOrganization))
        for (final session in sessions ?? const <Session>[])
          if (session.superAgentSettings?.avatar case AvatarImage(:final id)) id: ReadAvatar(sessionId: session.id),
      if (client.supports((features) => features.projectAvatars))
        for (final project in projects)
          if (project.avatar case AvatarImage(:final id)) id: ReadProjectAvatar(projectId: project.id),
    };
    _avatars.removeWhere((id, _) => !used.containsKey(id));
    await [
      for (final MapEntry(key: id, value: command) in used.entries)
        if (!_avatars.containsKey(id) && _readingAvatars.add(id)) _readAvatar(id, command),
    ].wait;
  }

  Future<void> _readAvatar(String id, Command command) async {
    try {
      final image = await client.request<AvatarData>(command);
      // 读取前可能又换了，以返回的 ID 为准。
      _avatars[image.id] = base64Decode(image.data);
      notifyListeners();
    } on Exception catch (error) {
      debugPrint('读取头像失败: $error');
    } finally {
      _readingAvatars.remove(id);
    }
  }

  void _onRefreshed(String? failure) {
    cache.changed();
    error = failure;
    notifyListeners();
  }
}

/// 同一个列表一次只读一份，读取期间又有变化时读完再读一次。
class _Refresh {
  _Refresh(this._load, this._done);

  final Future<void> Function() _load;
  final void Function(String? error) _done;
  bool _running = false;
  bool _again = false;

  Future<void> run() async {
    _again = true;
    if (_running) return;
    _running = true;
    try {
      while (_again) {
        _again = false;
        await _load();
      }
      _done(null);
    } on Disconnected {
      // 重连后会重新读取。
    } on Exception catch (error) {
      _done('$error');
    } finally {
      _running = false;
    }
  }
}

class _WorkbenchList<T> {
  final items = <String, T>{};
  Set<String>? changes;
  bool failed = false;

  void reset() {
    changes = null;
    failed = false;
  }
}
