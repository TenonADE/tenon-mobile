import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/conversation.dart';
import '../state/model_config.dart';
import '../state/new_task.dart';
import 'app_shell.dart';
import 'avatar_set.dart';
import 'choose.dart';
import 'computer_options.dart';
import 'domo_avatar.dart';
import 'domo_avatar_picker.dart';
import 'domo_projects.dart';
import 'line_icon.dart';
import 'model_picker.dart';
import 'plugin_toggle.dart';
import 'runtime_info.dart';
import 'section.dart';
import 'session_page.dart';
import 'theme.dart';
import 'tokens.gen.dart';
import 'usage_sheet.dart';

String? _blocked(Computer computer, Strings s, {bool creating = true}) {
  final client = computer.client;
  if (computer.status != ConnectionStatus.open) return s.editOffline(computer.host.name);
  if (client.ordinary) return s.domoRelay;
  if (!client.supports((f) => f.plugins) ||
      !client.supports((f) => f.topics) ||
      !client.supports((f) => f.sessionCollaboration)) {
    return creating ? s.domoNewUnsupported : s.domoOutdated;
  }
  if (computer.pluginError case final error?) return s.injectedFailed(error);
  return creating && computer.coordinator == null ? s.domoUnavailable : null;
}

void _chooseComputer(BuildContext context, Computers computers, ValueChanged<Computer> open, {Computer? selected}) {
  final s = Strings.of(context);
  choose(
    context,
    s.domoComputer,
    () => [
      for (final c in computers.shown)
        (
          title: c.host.name,
          detail: _blocked(c, s),
          selected: selected == c,
          danger: false,
          onTap: _blocked(c, s) == null ? () => open(c) : null,
        ),
    ],
    listenable: computers,
  );
}

class DomoHeader extends StatelessWidget {
  const DomoHeader(this.computers, {required this.empty, super.key});
  final Computers computers;
  final bool empty;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final shown = computers.shown;
    final canCreate = shown.any((c) => _blocked(c, s) == null);
    void open(Computer c) => AppShell.open(context, DomoPage(c));
    void create() {
      if (shown.length == 1) return open(shown.single);
      _chooseComputer(context, computers, open);
    }

    if (!canCreate && empty) {
      // 没有可创建的电脑时不出现创建按钮。离线原因已有连接提示。
      final online = shown.where((c) => c.status == ConnectionStatus.open);
      if (online.isEmpty) return const SizedBox.shrink();
      final c = online.first;
      if (c.client.ordinary ||
          !c.client.supports((f) => f.plugins) ||
          c.pluginError != null ||
          c.plugins.any((p) => p.manifest.contributes.coordinator == true)) {
        return _Note(_blocked(c, s)!);
      }
      return const SizedBox.shrink();
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: SpaceTokens.space16, right: SpaceTokens.space4),
          child: Row(
            children: [
              Expanded(child: Text('Domo', style: context.sizes.title(context.colors.textPrimary))),
              if (canCreate)
                IconButton(
                  tooltip: s.domoNewSuperAgent,
                  onPressed: create,
                  icon: LineIcon(LineIcons.plus, size: context.sizes.iconToolbar),
                ),
            ],
          ),
        ),
        if (!canCreate && shown.any((c) => c.status == ConnectionStatus.open))
          _Note(_blocked(shown.firstWhere((c) => c.status == ConnectionStatus.open), s)!),
        if (empty)
          InkWell(
            onTap: create,
            child: Padding(
              padding: const EdgeInsets.all(SpaceTokens.space12),
              child: Row(
                spacing: SpaceTokens.space12,
                children: [
                  DomoAvatar(null, id: 'first', mood: AvatarMood.idle, size: context.sizes.avatar),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.domoFirstAgent,
                          style: context.sizes.ui(context.colors.textPrimary, weight: FontWeight.w600),
                        ),
                        Text(s.domoFirstAgentHint, style: context.sizes.meta(context.colors.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class DomoPage extends StatefulWidget {
  const DomoPage(this.computer, {super.key, this.session});
  final Computer computer;
  final Session? session;

  /// 从首页进入时也让设置盖在自己的对话上，返回后可以直接发消息。
  static void settings(BuildContext context, Computer computer, Session session) {
    final shell = AppShell.of(context);
    SessionPage.open(context, computer, session);
    shell.navigator.push(ShellRoute(DomoPage(computer, session: session)));
  }

  @override
  State<DomoPage> createState() => _DomoPageState();
}

String? _value(String text) => text.trim().isEmpty ? null : text;

class _DomoPageState extends State<DomoPage> {
  late Computer _computer = widget.computer;
  DaemonClient get _client => _computer.client;
  late final Computers _computers = AppShell.of(context).widget.computers;
  late final _id = widget.session?.id;
  bool get _new => _id == null;
  Session? get _session => _new ? null : _computer.find(_id!, on: _computer)?.session ?? widget.session;
  late final Conversation? _chat = _new ? null : _computer.conversation(_id!);
  late final TextEditingController _name;
  late final TextEditingController _role;
  String? get _savedRole => _session?.superAgentSettings?.roleInstructions;
  String? _baseRole;
  String? _baseName;
  String? _pendingName;
  final _focus = FocusNode();
  late final AppLifecycleListener _lifecycle;
  AvatarUpdate? _avatar;
  SessionPlugin? _projects;
  bool _creating = false;
  bool _binding = false;
  bool _saving = false;
  bool _showRole = false;
  bool _more = false;
  bool _injected = false;
  bool _left = false;
  String? _failure;
  String? _roleError;
  String? _saved;
  Future<ContextStatus>? _refreshable;
  String? _runtimeId;
  RemoteTarget? _remote;
  SessionConfig? _config;
  List<RemoteRuntime> _others = const [];
  String? _remoteError;
  Object? _transport;
  String? _requestId;
  String? _requested;
  bool get _online => _computer.status == ConnectionStatus.open;
  bool get _supportsRole => _client.supports((f) => f.superAgentSettings);
  bool get _supportsAvatar => _supportsRole && !_client.ordinary && _client.supports((f) => f.sessionOrganization);
  bool get _dirty => _value(_role.text) != _savedRole;
  bool get _running =>
      !_new && (_computer.activityOf(_id!)?.status == ExecutionStatus.running || _chat!.running || _chat.sending);
  SessionPlugin? _coordinator(Session session) =>
      session.plugins?.where((p) => _computer.plugin(p.pluginId)?.manifest.contributes.coordinator == true).firstOrNull;
  SessionPlugin? get _bound => _new
      ? _projects ?? SessionPlugin(pluginId: _computer.coordinator?.manifest.id ?? 'super-agent')
      : _coordinator(_session!);

  @override
  void initState() {
    super.initState();
    _baseRole = _savedRole;
    _baseName = _session?.title;
    _name = TextEditingController(text: _baseName);
    final draft = _new ? null : _computers.roleDraft(_computer, _id!);
    if (draft != null && _value(draft.text) != _savedRole) _baseRole = draft.base;
    _role = TextEditingController(text: draft?.text ?? _savedRole);
    _lifecycle = AppLifecycleListener(onHide: _keep);
    _computer.addListener(_sync);
    _sync();
    if (_new) {
      AvatarSet.load(rootBundle).then((set) {
        if (mounted && _avatar == null) {
          setState(() => _avatar = BuiltinIcon(name: set.figures[Random().nextInt(set.figures.length)].name));
        }
      });
    } else {
      _focus.addListener(_blur);
    }
  }

  void _switchComputer(Computer next) {
    if (!mounted || next == _computer) return;
    _computer.removeListener(_sync);
    setState(() {
      _computer = next;
      _computer.addListener(_sync);
      _transport = null;
      _projects = null;
      _runtimeId = null;
      _remote = null;
      _config = null;
      _failure = null;
      _requested = null;
      _sync();
    });
  }

  void _sync() {
    if (_transport != _client.transport) {
      _transport = _client.transport;
      _others = const [];
      _remoteError = null;
      if (_online && _client.supports((f) => f.remoteRun)) _readRemotes(_computer, _transport);
    }
    if (_new) return;
    if (_pendingName == null && _baseName != _session?.title && _name.text == (_baseName ?? '')) {
      _baseName = _session?.title;
      _name.text = _baseName ?? '';
    }
    if (_baseRole != _savedRole && (_value(_role.text) == _baseRole || !_dirty)) {
      _baseRole = _savedRole;
      _role.text = _baseRole ?? '';
    }
  }

  Future<void> _readRemotes(Computer computer, Object? transport) async {
    try {
      final result = await _client.request<RemoteRuntimes>(const ListRemoteRuntimes());
      if (mounted && computer == _computer && transport == _transport) {
        setState(() => _others = result.runtimes.where((r) => r.remoteExecution == true).toList());
      }
    } on Exception catch (error) {
      if (mounted && computer == _computer && transport == _transport) setState(() => _remoteError = '$error');
    }
  }

  void _keep() {
    if (_new || _left) return;
    _computers.setRoleDraft(_computer, _id!, _dirty ? _role.text : null, base: _baseRole);
  }

  void _leave() {
    if (_left || _new) return;
    _saveName();
    _keep();
    _left = true;
    if (!_dirty || _saving) return;
    final s = Strings.of(context);
    final computers = _computers;
    final computer = _computer;
    final session = _session!;
    final shell = AppShell.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${s.domoRoleLeft}\n${s.domoRoleLeftHint}'),
        persist: false,
        action: SnackBarAction(
          label: s.domoRoleBack,
          onPressed: () {
            if (shell.mounted && computers.roleDraft(computer, session.id) != null) {
              DomoPage.settings(shell.context, computer, session);
            }
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    _computer.removeListener(_sync);
    _lifecycle.dispose();
    _keep();
    _focus.dispose();
    _name.dispose();
    _role.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final s = Strings.of(context);
    final computers = _computers;
    final computer = _computer;
    final messenger = ScaffoldMessenger.of(context);
    final avatar = _supportsAvatar ? _avatar : null;
    final role = _supportsRole ? _value(_role.text) : null;
    final command = CreateSession(
      runtimeId: _runtime!.id,
      remote: _remote,
      title: _name.text.trim(),
      config: _picked,
      plugins: [_bound!],
    );
    final key = jsonEncode(command);
    if (_requested != key) _requestId = null;
    _requested = key;
    _requestId ??= newRequestId();
    setState(() {
      _creating = true;
      _failure = null;
    });
    try {
      var session = await _client.request<Session>(command, requestId: _requestId);
      if (!computers.all.contains(computer)) return;
      computer.putSession(session);
      if (avatar != null || role != null) {
        try {
          session = await _client.request<Session>(
            SetSuperAgentSettings(
              sessionId: session.id,
              avatar: avatar == null ? null : Nullable(avatar),
              roleInstructions: role == null ? null : Nullable(role),
            ),
          );
          if (computers.all.contains(computer)) computer.putSession(session);
        } on Exception catch (error) {
          if (role != null) computers.setRoleDraft(computer, session.id, role);
          if (messenger.mounted) {
            messenger.showSnackBar(
              SnackBar(content: Text('${role == null ? s.domoCreateFailed : s.domoCreatePartial} · $error')),
            );
          }
        }
      }
      if (mounted && ModalRoute.of(context)!.isCurrent && computers.all.contains(computer)) {
        SessionPage.open(AppShell.of(context).context, computer, session);
      }
    } on Exception catch (error) {
      if (error is! Disconnected) _requestId = null;
      if (mounted) {
        setState(() {
          _creating = false;
          _failure = error is Disconnected ? s.newTaskUnconfirmed : s.domoNewFailed('$error');
        });
      }
    }
  }

  void _blur() {
    if (!_focus.hasFocus) _saveName();
  }

  void _saveName() {
    if (_new || _left || !_computer.manageable) return;
    final name = _name.text.trim();
    if (name == (_pendingName ?? _baseName)) return;
    if (name.isEmpty) {
      _name.text = _session?.title ?? '';
      return;
    }
    _pendingName = name;
    _name.text = name;
    _write(UpdateSession(sessionId: _id!, title: name));
  }

  Future<void> _write(Command command) async {
    final computer = _computer;
    final computers = _computers;
    final messenger = ScaffoldMessenger.of(context);
    final s = Strings.of(context);
    try {
      final updated = await _client.request<CommandResult>(command);
      if (updated is Session && computers.all.contains(computer)) {
        if (command is UpdateSession && _pendingName == command.title) {
          _baseName = updated.title;
          _pendingName = null;
        }
        computer.putSession(updated);
      }
    } on Exception catch (error) {
      if (mounted && command is UpdateSession && _pendingName == command.title) {
        _pendingName = null;
        _baseName = _session?.title;
        if (_name.text == command.title) _name.text = _baseName ?? '';
      }
      if (messenger.mounted) messenger.showSnackBar(SnackBar(content: Text(s.changeFailed('$error'))));
    }
  }

  Future<void> _pickAvatar() async {
    final current = _new ? _avatar : _session?.superAgentSettings?.avatar;
    final result = await pickDomoAvatar(context, current is BuiltinIcon ? current : null);
    if (result == null || !mounted || !_supportsAvatar || !_online) return;
    if (_new) {
      setState(() => _avatar = result.value);
    } else {
      await _write(SetSuperAgentSettings(sessionId: _id!, avatar: result));
    }
  }

  Future<Session> _latest() async {
    final result = await _client.request<ListSessionsResult>(const ListSessions());
    return result.sessions.firstWhere((session) => session.id == _id);
  }

  Future<void> _saveRole() async {
    final text = _role.text;
    final old = _baseRole;
    final s = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final computers = _computers;
    final computer = _computer;
    final id = _id!;
    _keep();
    setState(() {
      _saving = true;
      _roleError = null;
    });
    try {
      final latest = await _latest();
      final saved = latest.superAgentSettings?.roleInstructions;
      if (saved != old && saved != _value(text)) {
        _baseRole = saved;
        if (computers.all.contains(computer)) computer.putSession(latest);
        if (mounted && !_left) {
          _roleError = s.domoConflict;
        } else if (messenger.mounted) {
          messenger.showSnackBar(SnackBar(content: Text(s.domoConflict)));
        }
        return;
      }
      final updated = await _client.request<Session>(
        SetSuperAgentSettings(sessionId: id, roleInstructions: Nullable(_value(text))),
      );
      if (!computers.all.contains(computer)) return;
      _baseRole = _value(text);
      computer.putSession(updated);
      if (computers.roleDraft(computer, id)?.text == text) computers.setRoleDraft(computer, id, null);
      if (mounted) {
        _saved = old == null ? s.domoRoleSaved : s.domoRoleSavedLater;
        if (!_left && old != null && _client.supports((f) => f.contextRefresh)) {
          _refreshable = _client.request<ContextStatus>(GetContextStatus(sessionId: id));
          _refreshable!.ignore();
        }
      }
    } catch (error) {
      final message = s.domoRoleFailed('$error');
      if (mounted && !_left) {
        _roleError = message;
      } else if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 绑定要整份提交。先重读，只改点选的项目或插件，并保留其他端的更改。
  Future<void> _bind({ProjectChange? project, String? plugin, bool on = false}) async {
    if (_binding || !mounted) return;
    final s = Strings.of(context);
    final computer = _computer;
    final computers = _computers;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _binding = true);
    try {
      final latest = await _latest();
      final coordinator = _coordinator(latest);
      if (coordinator == null) throw Exception(s.domoUnavailable);
      final bindings = [
        for (final p in latest.plugins!)
          if (p == coordinator && project != null)
            project(managed(p, latest.projectId))
          else if (p.pluginId != plugin)
            p,
        if (plugin != null && on) SessionPlugin(pluginId: plugin),
      ];
      if (!_client.supports((f) => f.remoteProjects) && bindings.any((b) => b.remoteProjects != null)) {
        throw Exception(s.domoRemoteProjectsOld);
      }
      final updated = await _client.request<Session>(SetSessionPlugins(sessionId: _id!, plugins: bindings));
      if (computers.all.contains(computer)) computer.putSession(updated);
    } catch (error) {
      if (messenger.mounted) messenger.showSnackBar(SnackBar(content: Text(s.changeFailed('$error'))));
    } finally {
      if (mounted) setState(() => _binding = false);
    }
  }

  Runtime? get _runtime {
    if (_chat?.handoff.runtime case final next?) return next;
    final id = _new ? _runtimeId : _session!.runtimeId;
    final peer = _new ? _remote : _session?.remote;
    if (peer != null) {
      return _others.where((r) => r.peerId == peer.peerId && r.runtime.id == id).firstOrNull?.runtime ??
          _computer.peer(peer.peerId)?.runtimeById(id!);
    }
    if (id != null) return _computer.runtimeById(id);
    final last = _computer.choices.runtimeOf(_computer.host.id);
    final usable = _computer.runtimes.where(NewTask.usable);
    return usable.where((r) => r.id == last).firstOrNull ?? usable.firstOrNull;
  }

  SessionConfig get _picked =>
      _new ? completeConfig(_runtime!, _config ?? _computer.choices.modelOf(_runtime!)) : _chat!.configOf(_session!);

  void _pick(Runtime runtime, [RemoteTarget? remote]) {
    if (!mounted) return;
    final mode = _new ? null : _chat!.configOf(_session!).permissionMode;
    final config = _computer.choices.modelOf(
      runtime,
      permissionMode: runtime.capabilities.permissionModes.contains(mode) ? mode : null,
    );
    if (_new) {
      setState(() {
        _runtimeId = runtime.id;
        _remote = remote;
        _config = config;
      });
    } else if (_session!.runtimeId == runtime.id && _session!.remote?.peerId == remote?.peerId) {
      _chat!.leave();
    } else {
      _chat!.handoff
        ..runtime = runtime
        ..remote = remote;
      _chat.configure(_session!, config);
    }
  }

  List<Widget> _model(Strings s, bool enabled) {
    final runtime = _runtime;
    final peer = _new
        ? _remote
        : _chat!.handoff.runtime != null
        ? _chat.handoff.remote
        : _session!.remote;
    final id = runtime?.id;
    final labels = [
      s.assistant,
      ...modelLabels(s, runtime, runtime == null ? const SessionConfig() : _picked),
      s.permission,
    ];
    final pickable = enabled && (_new || !_running && _bound != null && _client.supports((f) => f.topics));
    final modes = runtime == null
        ? null
        : permissionOptions(s, runtime.capabilities, _picked, onPick: (config) => setState(() => _config = config));
    final remoteName = peer == null
        ? null
        : _computer.nameOf(peer.peerId) ??
              _others.where((r) => r.peerId == peer.peerId).firstOrNull?.name ??
              s.otherComputer;
    return [
      ChoiceField(
        label: s.assistant,
        labels: labels,
        value: [
          ?remoteName,
          runtime == null ? _session?.runtimeId ?? s.partnerPick : runtimeDisplayName(runtime, _computer.runtimes),
        ].join(' · '),
        detail: runtime == null
            ? s.noUsableAssistant
            : !_new
            ? s.permissionNext
            : null,
        onTap: !pickable
            ? null
            : () => choose(
                context,
                s.assistant,
                () => [
                  for (final r in sortRuntimes(_computer.runtimes))
                    runtimeOption(s, r, selected: r.id == id && peer == null, onTap: () => _pick(r)),
                  for (final other in _others)
                    (
                      title: '${other.name} · ${runtimeDisplayName(other.runtime, _computer.runtimes)}',
                      detail: other.access != PeerAccess.full || other.remoteExecutionEnabled != true
                          ? s.domoRemoteOff
                          : runtimeOption(s, other.runtime, selected: false, onTap: () {}).detail,
                      selected: other.peerId == peer?.peerId && other.runtime.id == id,
                      danger: false,
                      onTap:
                          other.access == PeerAccess.full &&
                              other.remoteExecutionEnabled == true &&
                              NewTask.usable(other.runtime)
                          ? () => _pick(other.runtime, RemoteTarget(peerId: other.peerId))
                          : null,
                    ),
                  if (_remoteError != null && _others.isEmpty)
                    (title: s.injectedFailed(_remoteError!), detail: null, selected: false, danger: false, onTap: null),
                ],
                listenable: _computer,
              ),
      ),
      if (runtime != null) ...[
        ...modelFields(
          context,
          current: () => _runtime == null ? null : (_runtime!, _picked),
          labels: labels,
          listenable: Listenable.merge([_computer, _chat]),
          onChanged: !enabled
              ? null
              : (config) {
                  if (_new) {
                    setState(() => _config = config);
                  } else {
                    _chat!.configure(_session!, config);
                  }
                },
        ),
        if (_new)
          ChoiceField(
            label: s.permission,
            labels: labels,
            value: _picked.planMode == true ? s.plan : modeName(s, _picked.permissionMode),
            danger: _picked.permissionMode == PermissionMode.fullAccess,
            onTap: enabled && modes!.isNotEmpty
                ? () => choose(context, s.permission, () => [for (final item in modes) item.$2], listenable: _computer)
                : null,
          ),
      ],
    ];
  }

  Widget _identity(Strings s, bool enabled) {
    final avatar = _new ? _avatar : _session?.superAgentSettings?.avatar;
    final image = avatar is AvatarUpload
        ? base64Decode(avatar.data)
        : _new
        ? null
        : _computer.avatarOf(_session!);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
      child: Row(
        spacing: SpaceTokens.space12,
        children: [
          Semantics(
            label: s.domoChange,
            button: true,
            child: InkWell(
              onTap: enabled && _supportsAvatar ? _pickAvatar : null,
              child: DomoAvatar(
                avatar is Avatar ? avatar : null,
                id: _id ?? 'draft',
                mood: AvatarMood.idle,
                image: image,
                size: context.sizes.avatar + SpaceTokens.space16,
              ),
            ),
          ),
          Expanded(
            child: TextField(
              controller: _name,
              focusNode: _focus,
              enabled: enabled && (_new || _computer.manageable),
              style: context.sizes.input(context.sizes.title(context.colors.textPrimary)),
              decoration: InputDecoration(hintText: s.domoNamePlaceholder, border: InputBorder.none),
            ),
          ),
        ],
      ),
    );
  }

  Widget _instructions(Strings s, int over) {
    final changed = !_new && _dirty;
    return Section(
      title: _new ? null : s.domoRole,
      children: [
        if (_new)
          SettingRow(
            s.domoRole,
            value: s.domoOptional,
            expanded: _showRole,
            onTap: !_supportsRole ? null : () => setState(() => _showRole = !_showRole),
          ),
        if (!_supportsRole)
          _Note(s.domoOutdated)
        else if (!_new || _showRole) ...[
          if (_new) _Note(s.domoRoleDesc),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16),
            child: TextField(
              controller: _role,
              enabled: !_creating && !_saving,
              minLines: 3,
              maxLines: 8,
              onChanged: (_) {
                _saved = _roleError = null;
              },
              style: context.sizes.input(context.sizes.ui(context.colors.textPrimary)),
              decoration: InputDecoration(hintText: s.domoRolePlaceholder, border: InputBorder.none),
            ),
          ),
          if (changed) ...[
            _Note(_online ? s.domoRoleUnsaved : s.domoRoleOffline),
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: _saving
                      ? null
                      : () {
                          _baseRole = _savedRole;
                          _roleError = null;
                          _role.text = _savedRole ?? '';
                          _keep();
                        },
                  child: Text(s.domoRoleDiscard),
                ),
                TextButton(onPressed: _online && !_saving && over <= 0 ? _saveRole : null, child: Text(s.save)),
              ],
            ),
          ] else if (_saved case final text?) ...[
            _Note(text),
            if (text == s.domoRoleSavedLater && _online && !_running && _client.supports((f) => f.contextRefresh))
              FutureBuilder(
                future: _refreshable,
                builder: (context, result) => result.data?.canRefresh == true
                    ? TextButton(
                        onPressed: () {
                          setState(() => _saved = null);
                          _write(RefreshContext(sessionId: _id!));
                        },
                        child: Text(s.domoRefreshNow),
                      )
                    : const SizedBox.shrink(),
              ),
          ],
          if (_roleError case final error?) ...[
            _Note(error, error: true),
            _Note(_savedRole == null ? s.domoRoleActualEmpty : '${s.domoRoleActual}\n$_savedRole'),
          ],
        ],
        if (over > 0) _Note(s.domoRoleOver(over), error: true),
      ],
    );
  }

  Widget _extras(Strings s, String? blocked) {
    final ids = {
      for (final p in _computer.plugins)
        if (bindable(p) && p.autoBind != true) p.manifest.id,
      for (final b in _session!.plugins ?? const <SessionPlugin>[])
        if (_computer.plugin(b.pluginId) == null && b.pluginId != 'super-agent') b.pluginId,
    };
    Widget toggle(String id) {
      final p = _computer.plugin(id);
      return PluginToggle(
        id,
        p,
        checked: _session!.plugins?.any((b) => b.pluginId == id) == true,
        description: p == null
            ? s.domoPluginMissing
            : p.enabled
            ? null
            : s.domoPluginInactive(p.status == PluginInfoStatus.failed ? s.domoFailedStatus : s.domoInactive),
        onChanged: blocked != null || _binding ? null : (on) => _bind(plugin: id, on: on),
      );
    }

    return Section(
      divided: true,
      children: [
        SettingRow(s.domoMore, expanded: _more, onTap: () => setState(() => _more = !_more)),
        if (_more) ...[
          if (blocked == s.domoBusy) _Note(blocked!),
          for (final id in ids) toggle(id),
          if (_client.supports((f) => f.contextRefresh))
            ComputerOptions(_computer, tidyOnly: true)
          else
            SettingRow(s.domoTidy, description: s.domoOutdated),
          SettingRow(
            s.injectedTitle,
            expanded: _injected,
            onTap: _online ? () => setState(() => _injected = !_injected) : null,
          ),
          if (_injected && _online)
            Padding(padding: const EdgeInsets.all(SpaceTokens.space16), child: Injected(_computer, _id!)),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: Listenable.merge([_computer, _name, _role, _chat]),
        builder: (context, _) {
          final s = Strings.of(context);
          final enabled = _online && !_creating;
          final over = _role.text.runes.length - 4000;
          final blocked =
              _blocked(_computer, s, creating: _new) ??
              (_session?.readOnly == true
                  ? s.domoReadOnly
                  : _running
                  ? s.domoBusy
                  : _bound == null
                  ? s.domoUnavailable
                  : null);
          final ready =
              enabled &&
              blocked == null &&
              over <= 0 &&
              _name.text.trim().isNotEmpty &&
              _runtime != null &&
              NewTask.usable(_runtime!);
          return PopScope(
            onPopInvokedWithResult: (popped, _) {
              if (popped) _leave();
            },
            child: Column(
              children: [
                PageBar(
                  _new ? s.domoNewSuperAgent : s.domoTitle,
                  trailing: _new ? TextButton(onPressed: ready ? _create : null, child: Text(s.domoCreate)) : null,
                ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + SpaceTokens.space24),
                    children: [
                      if (_new) _Note(s.domoHint),
                      if (!_online || _new && blocked != null)
                        _Note(blocked!)
                      else if (!_supportsAvatar)
                        _Note(_client.ordinary ? s.domoRelay : s.domoOutdated),
                      if (_failure case final error?) _Note(error, error: true),
                      Section(
                        divided: true,
                        children: [
                          _identity(s, enabled),
                          if (!_new) SettingRow(s.domoComputer, value: _computer.host.name),
                          if (!_new) ..._model(s, enabled),
                        ],
                      ),
                      if (_bound case final bound?)
                        DomoProjects(
                          _computer,
                          managed(bound, _session?.projectId),
                          sessionId: _id,
                          note: _new || !_online || _client.ordinary ? null : blocked,
                          onChange: !enabled || blocked != null || _binding
                              ? null
                              : (change) {
                                  if (_new) {
                                    setState(() => _projects = change(bound));
                                  } else {
                                    _bind(project: change);
                                  }
                                },
                        )
                      else if (blocked != null && _online && !_client.ordinary)
                        _Note(blocked),
                      if (_new)
                        Section(
                          divided: true,
                          children: [
                            if (_computers.shown.length > 1)
                              SettingRow(
                                s.domoComputer,
                                value: _computer.host.name,
                                onTap: _creating
                                    ? null
                                    : () => _chooseComputer(context, _computers, _switchComputer, selected: _computer),
                              ),
                            ..._model(s, enabled),
                          ],
                        ),
                      _instructions(s, over),
                      if (!_new) _extras(s, blocked),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.error = false});
  final String text;
  final bool error;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
    child: Text(text, style: context.sizes.meta(error ? context.colors.error : context.colors.textSecondary)),
  );
}
