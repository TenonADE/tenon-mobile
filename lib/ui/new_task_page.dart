import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/new_task.dart';
import '../state/tasks.dart';
import 'app_shell.dart';
import 'choose.dart';
import 'connection_notice.dart';
import 'mention_field.dart';
import 'section.dart';
import 'session_page.dart';
import 'theme.dart';

/// 新建任务：写第一条消息，选在哪里、由谁、怎么做。
class NewTaskPage extends StatefulWidget {
  const NewTaskPage(this.computers, {super.key, this.computer, this.projectId, this.group});

  final Computers computers;

  /// 先选好的电脑和它上面的项目。
  final Computer? computer;
  final String? projectId;

  /// 建好后加入的对话分组。
  final Group? group;

  @override
  State<NewTaskPage> createState() => _NewTaskPageState();
}

class _NewTaskPageState extends State<NewTaskPage> {
  /// 依次取：先选好的，首页选中的，写到一半的，第一台连着的。
  late Computer _computer = () {
    final all = widget.computers.shown;
    return widget.computer ??
        all.where((item) => item.newTask.text.text.isNotEmpty).firstOrNull ??
        all.where((item) => item.status == ConnectionStatus.open).firstOrNull ??
        all.first;
  }();

  /// 建好了，还没进入。
  Session? _created;

  NewTask get _task => _computer.newTask;

  /// 选的项目和 [NewTaskPage.group] 的成员不在一起时不能加入。
  bool get _joins {
    final tasks = Tasks(widget.computers.all);
    return tasks.accepts(widget.group!.id, tasks.folderOf(_computer, _task.project?.id));
  }

  @override
  void initState() {
    super.initState();
    _task.load();
    if (widget.projectId case final id?) _task.pickProject(id);
    // 上次离开时还没建完。
    if (_task.starting case final starting?) _enter(starting);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context)! && _created != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _show());
    }
  }

  /// 建好后进入会话。用户已经离开就不打扰，分栏时去了用量或设置就等回来再进。
  Future<void> _enter(Future<Session?> starting) async {
    _created = await starting;
    if (mounted && ModalRoute.of(context)!.isCurrent) _show();
  }

  void _show() {
    final created = _created;
    if (created == null || !mounted) return;
    // 从外壳打开，右栏只留新的对话。
    SessionPage.open(AppShell.of(context).context, _computer, created);
  }

  /// 写好的话带到新选的电脑，那边已经写了别的就各留各的。
  void _move(Computer next) {
    final text = _task.text;
    if (next.newTask.text.text.isEmpty) {
      next.newTask.text.text = text.text;
      text.clear();
    }
    setState(() => _computer = next);
    next.newTask.load();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([widget.computers, _task, _task.text]),
          builder: (context, _) {
            final NewTask(:text, :failure, :interrupted, :projects, :project, :runtime) = _task;
            final starting = _task.starting != null;
            final online = _computer.status == ConnectionStatus.open && !_computer.outdated;
            final ready = online && !starting && project != null && runtime != null && text.text.trim().isNotEmpty;
            return Column(
              children: [
                PageBar(strings.newTask),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(top: 4, bottom: 12),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 8,
                          children: [
                            if (_computer.outdated)
                              _Notice(strings.pagingUpgrade(_computer.host.name), colors.waitingSurface)
                            else if (!online)
                              ConnectionNotice(_computer),
                            if (interrupted)
                              _Notice(strings.newTaskInterrupted, colors.waitingSurface)
                            else if (failure != null)
                              _Notice(strings.newTaskFailed(_describe(strings, failure)), colors.errorSurface),
                            MentionField(
                              _computer,
                              text,
                              // 等结果时不能改，否则分不清发出的是哪一版。
                              enabled: !starting,
                              below: true,
                              builder: (focus, button) => DecoratedBox(
                                decoration: BoxDecoration(color: colors.raised, borderRadius: TenonRadius.lg),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    TextField(
                                      controller: text,
                                      focusNode: focus,
                                      readOnly: starting,
                                      minLines: 4,
                                      maxLines: 10,
                                      style: context.sizes.body(starting ? colors.textTertiary : colors.textPrimary),
                                      decoration: InputDecoration(
                                        hintText: strings.newTaskHint,
                                        hintStyle: TextStyle(color: colors.textTertiary),
                                        filled: true,
                                        fillColor: colors.raised,
                                        border: const OutlineInputBorder(
                                          borderRadius: TenonRadius.lg,
                                          borderSide: BorderSide.none,
                                        ),
                                      ),
                                    ),
                                    ?button,
                                  ],
                                ),
                              ),
                            ),
                            if (widget.group case Group(:final name) when _computer.organizable)
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                child: Text(
                                  _joins ? strings.groupJoins(name) : strings.groupJoinsNot(name),
                                  style: context.sizes.meta(colors.textSecondary),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Section(divided: true, children: _fields(strings, enabled: !starting)),
                      if (_computer.status == ConnectionStatus.open && _computer.sessions != null && projects.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: Text(strings.noProjectsHint, style: context.sizes.meta(colors.textSecondary)),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: FilledButton(
                    onPressed: ready
                        ? () => _enter(_task.start(group: widget.group != null && _joins ? widget.group : null))
                        : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      disabledBackgroundColor: colors.raised,
                    ),
                    child: Text(starting ? strings.newTaskStarting : strings.newTaskStart),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _fields(Strings strings, {required bool enabled}) {
    final NewTask(:checking, :loadError, :project, :runtime, :model, :config) = _task;
    final plan = config.planMode == true;
    final mode = config.permissionMode ?? runtime?.capabilities.defaultPermissionMode;
    final settings = model?.optionDescriptors ?? const <ModelOptionDescriptor>[];
    final labels = [
      strings.computer,
      strings.project,
      strings.assistant,
      strings.model,
      for (final option in settings) optionLabel(strings, option),
      strings.permission,
    ];
    Widget field(
      String label,
      String value,
      List<Option> Function(Strings) options, {
      String? detail,
      bool danger = false,
      VoidCallback? onOpen,
    }) => ChoiceField(
      label: label,
      labels: labels,
      value: value,
      detail: detail,
      danger: danger,
      onTap: enabled
          ? () {
              onOpen?.call();
              // 内容随连接和 Agent 状态更新。
              choose(context, label, () => options(strings), listenable: Listenable.merge([widget.computers, _task]));
            }
          : null,
    );
    return [
      if (widget.computers.all.length > 1) field(strings.computer, _computer.host.name, _computerOptions),
      field(strings.project, project?.name ?? strings.notChosen, _projectOptions),
      field(
        strings.assistant,
        runtime != null
            ? capitalize(runtime.harness)
            : checking
            ? strings.loadingAssistants
            : strings.notChosen,
        _runtimeOptions,
        detail: loadError != null
            ? strings.assistantsFailed('$loadError')
            : runtime == null && !checking
            ? strings.noUsableAssistant
            : null,
        // 可能刚在电脑上装好或登录。
        onOpen: () => _task.load(recheck: true),
      ),
      if (runtime != null) ...[
        field(strings.model, modelOf(runtime, config.modelId) ?? defaultModel(strings, runtime), _modelOptions),
        for (final option in settings)
          field(
            optionLabel(strings, option),
            optionValue(strings, option, config.options?[option.id]),
            (strings) => valueOptions(
              strings,
              option,
              _task.config.options?[option.id],
              onPick: (value) => _task.pickOption(option.id, value),
            ),
          ),
        if (runtime.capabilities case RuntimeCapabilities(:final permissionModes, :final planMode)
            when permissionModes.isNotEmpty || planMode)
          field(
            strings.permission,
            plan ? strings.permissionMode(_plan) : modeName(strings, mode),
            _modeOptions,
            detail: plan ? strings.permissionHint(_plan) : modeHint(strings, mode),
            danger: !plan && mode == PermissionMode.fullAccess,
          ),
      ],
    ];
  }

  List<Option> _computerOptions(Strings strings) => [
    for (final computer in widget.computers.shown)
      (
        title: computer.host.name,
        detail: computer.outdated
            ? strings.pagingUpgrade(computer.host.name)
            : switch (computer.status) {
                ConnectionStatus.open => null,
                ConnectionStatus.connecting => strings.stateConnecting,
                ConnectionStatus.reconnecting => strings.stateReconnecting,
                ConnectionStatus.untrusted => strings.reasonUntrusted,
                ConnectionStatus.incompatible => strings.pairIncompatible,
              },
        selected: computer == _computer,
        danger: false,
        onTap: computer.status == ConnectionStatus.open && !computer.outdated ? () => _move(computer) : null,
      ),
  ];

  List<Option> _projectOptions(Strings strings) => [
    for (final Project(:id, :name, :path) in _task.projects)
      (title: name, detail: path, selected: id == _task.project?.id, danger: false, onTap: () => _task.pickProject(id)),
  ];

  List<Option> _runtimeOptions(Strings strings) => [
    for (final runtime in _task.runtimes ?? const <Runtime>[])
      runtimeOption(
        strings,
        runtime,
        selected: runtime.id == _task.runtime?.id,
        onTap: () => _task.pickRuntime(runtime.id),
      ),
  ];

  List<Option> _modelOptions(Strings strings) {
    final runtime = _task.runtime;
    if (runtime == null) return const [];
    final picked = _task.config.modelId;
    return [
      (
        title: defaultModel(strings, runtime),
        detail: strings.defaultModelHint,
        selected: picked == null,
        danger: false,
        onTap: () => _task.pickModel(null),
      ),
      ...modelOptions(runtime, picked, onPick: _task.pickModel),
    ];
  }

  List<Option> _modeOptions(Strings strings) {
    final runtime = _task.runtime;
    if (runtime == null) return const [];
    final plan = _task.config.planMode == true;
    final picked = _task.config.permissionMode;
    final RuntimeCapabilities(:permissionModes, :defaultPermissionMode, :planMode) = runtime.capabilities;
    return [
      (
        title: strings.permissionDefault,
        detail: defaultPermissionMode == null
            ? modeHint(strings, null)
            : strings.permissionDefaultHint(modeName(strings, defaultPermissionMode)),
        selected: !plan && picked == null,
        danger: false,
        onTap: () => _task.pickMode(null),
      ),
      ...modeOptions(strings, permissionModes, plan ? null : picked, onPick: _task.pickMode),
      if (planMode)
        (
          title: strings.permissionMode(_plan),
          detail: strings.permissionHint(_plan),
          selected: plan,
          danger: false,
          onTap: _task.pickPlan,
        ),
    ];
  }

  /// 计划模式在权限文案里的名字。
  static const _plan = 'plan';

  static String _describe(Strings strings, Object failure) => switch (failure) {
    RequestFailed(error: CommandError(code: 'RuntimeNotInstalled')) => strings.assistantNotInstalled,
    RequestFailed(error: CommandError(code: 'RuntimeNotLoggedIn')) => strings.assistantNotLoggedIn,
    _ => '$failure',
  };
}

class _Notice extends StatelessWidget {
  const _Notice(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: color, borderRadius: TenonRadius.md),
      child: Text(text, style: context.sizes.meta(context.colors.textPrimary)),
    ),
  );
}
