import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/new_task.dart';
import '../state/tasks.dart';
import 'connection_notice.dart';
import 'section.dart';
import 'session_page.dart';
import 'theme.dart';

/// 选择列表里的一项。[onTap] 为 null 时不能选，[detail] 说明原因。
typedef _Option = ({String title, String? detail, bool selected, bool danger, VoidCallback? onTap});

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
  /// 依次取：先选好的，写到一半的，第一台连着的。
  late Computer _computer = () {
    final all = widget.computers.all;
    return widget.computer ??
        all.where((item) => item.newTask.text.text.isNotEmpty).firstOrNull ??
        all.where((item) => item.status == ConnectionStatus.open).firstOrNull ??
        all.first;
  }();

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

  /// 建好后进入会话。用户已经离开就不打扰。
  Future<void> _enter(Future<Session?> starting) async {
    final computer = _computer;
    final session = await starting;
    if (session == null || !mounted) return;
    await Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => SessionPage(computer, session)));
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        tooltip: strings.back,
                        icon: Icon(Icons.arrow_back, size: 20, color: colors.textSecondary),
                      ),
                      Text(
                        strings.newTask,
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: colors.textPrimary),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    children: [
                      if (_computer.outdated)
                        _Notice(strings.pagingUpgrade(_computer.host.name), colors.waitingSurface)
                      else if (!online)
                        ConnectionNotice(_computer),
                      if (interrupted)
                        _Notice(strings.newTaskInterrupted, colors.waitingSurface)
                      else if (failure != null)
                        _Notice(strings.newTaskFailed(_describe(strings, failure)), colors.errorSurface),
                      const SizedBox(height: 8),
                      TextField(
                        controller: text,
                        // 等结果时不能改，否则分不清发出的是哪一版。
                        readOnly: starting,
                        minLines: 4,
                        maxLines: 10,
                        style: TextStyle(fontSize: 15, color: starting ? colors.textTertiary : colors.textPrimary),
                        decoration: InputDecoration(
                          hintText: strings.newTaskHint,
                          hintStyle: TextStyle(color: colors.textTertiary),
                          filled: true,
                          fillColor: colors.raised,
                          border: const OutlineInputBorder(borderRadius: TenonRadius.xxl),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: TenonRadius.xxl,
                            borderSide: BorderSide(color: colors.borderDefault),
                          ),
                        ),
                      ),
                      if (widget.group case Group(:final name) when _computer.organizable)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                          child: Text(
                            _joins ? strings.groupJoins(name) : strings.groupJoinsNot(name),
                            style: TextStyle(fontSize: 12.5, color: colors.textSecondary),
                          ),
                        ),
                      Section(children: _fields(strings, enabled: !starting)),
                      if (_computer.status == ConnectionStatus.open && _computer.sessions != null && projects.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                          child: Text(
                            strings.noProjectsHint,
                            style: TextStyle(fontSize: 12.5, height: 1.4, color: colors.textSecondary),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: FilledButton(
                    onPressed: ready
                        ? () => _enter(_task.start(group: widget.group != null && _joins ? widget.group : null))
                        : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      shape: const RoundedRectangleBorder(borderRadius: TenonRadius.xl),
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
    final modelOptions = model?.optionDescriptors ?? const <ModelOptionDescriptor>[];
    String labelOf(ModelOptionDescriptor option) => strings.modelOption(_optionKey(option), option.label);
    final labels = [
      strings.computer,
      strings.project,
      strings.assistant,
      strings.model,
      ...modelOptions.map(labelOf),
      strings.permission,
    ];
    Widget field(
      String label,
      String value,
      List<_Option> Function(Strings) options, {
      String? detail,
      bool danger = false,
      VoidCallback? onOpen,
    }) => _Field(
      label: label,
      labels: labels,
      value: value,
      detail: detail,
      danger: danger,
      onTap: enabled
          ? () {
              onOpen?.call();
              _choose(label, () => options(strings));
            }
          : null,
    );
    return [
      if (widget.computers.all.length > 1) field(strings.computer, _computer.host.name, _computerOptions),
      field(strings.project, project?.name ?? strings.notChosen, _projectOptions),
      field(
        strings.assistant,
        runtime != null
            ? _nameOf(runtime)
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
        field(strings.model, _modelOf(runtime, config.modelId) ?? _defaultModel(strings, runtime), _modelOptions),
        for (final option in modelOptions)
          field(labelOf(option), _valueOf(strings, option, config), (strings) => _valueOptions(strings, option)),
        if (runtime.capabilities case RuntimeCapabilities(:final permissionModes, :final planMode)
            when permissionModes.isNotEmpty || planMode)
          field(
            strings.permission,
            plan ? strings.permissionMode(_plan) : _modeName(strings, mode),
            _modeOptions,
            detail: plan ? strings.permissionHint(_plan) : _modeHint(strings, mode),
            danger: !plan && mode == PermissionMode.fullAccess,
          ),
      ],
    ];
  }

  /// 打开选择列表，内容随连接和助手状态更新。
  Future<void> _choose(String title, List<_Option> Function() options) => showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: ListenableBuilder(
          listenable: Listenable.merge([widget.computers, _task]),
          builder: (context, _) {
            final all = options();
            return ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 12),
              itemCount: all.length + 1,
              itemBuilder: (_, index) => index == 0
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                      child: Text(
                        title,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.colors.textTertiary),
                      ),
                    )
                  : _OptionRow(all[index - 1]),
            );
          },
        ),
      ),
    ),
  );

  List<_Option> _computerOptions(Strings strings) => [
    for (final computer in widget.computers.all)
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

  List<_Option> _projectOptions(Strings strings) => [
    for (final Project(:id, :name, :path) in _task.projects)
      (title: name, detail: path, selected: id == _task.project?.id, danger: false, onTap: () => _task.pickProject(id)),
  ];

  List<_Option> _runtimeOptions(Strings strings) => [
    for (final runtime in _task.runtimes ?? const <Runtime>[])
      (
        title: _nameOf(runtime),
        detail: switch (runtime.discoveryStatus) {
          null || RuntimeDiscoveryStatus.ready => runtime.accountId,
          RuntimeDiscoveryStatus.discovering => strings.assistantDiscovering,
          RuntimeDiscoveryStatus.notInstalled => strings.assistantNotInstalled,
          RuntimeDiscoveryStatus.notLoggedIn => strings.assistantNotLoggedIn,
          RuntimeDiscoveryStatus.failed => strings.assistantUnavailable(runtime.discoveryError!),
        },
        selected: runtime.id == _task.runtime?.id,
        danger: false,
        onTap: NewTask.usable(runtime) ? () => _task.pickRuntime(runtime.id) : null,
      ),
  ];

  List<_Option> _modelOptions(Strings strings) {
    final runtime = _task.runtime;
    if (runtime == null) return const [];
    final picked = _task.config.modelId;
    return [
      (
        title: _defaultModel(strings, runtime),
        detail: strings.defaultModelHint,
        selected: picked == null,
        danger: false,
        onTap: () => _task.pickModel(null),
      ),
      for (final RuntimeModel(:id, :label) in runtime.models)
        (
          title: label,
          detail: id == label ? null : id,
          selected: id == picked,
          danger: false,
          onTap: () => _task.pickModel(id),
        ),
    ];
  }

  /// 一个模型选项的各个取值。助手没说默认是哪个时，多一项“默认”。
  List<_Option> _valueOptions(Strings strings, ModelOptionDescriptor option) {
    final value = _task.config.options?[option.id];
    _Option row(String title, Object? next, {required bool selected}) =>
        (title: title, detail: null, selected: selected, danger: false, onTap: () => _task.pickOption(option.id, next));
    return switch (option) {
      SelectOptionDescriptor(:final options, :final defaultValue) => [
        if (defaultValue == null) row(strings.optionDefault, null, selected: value == null),
        for (final choice in options)
          row(_choiceName(strings, option, choice), choice.id, selected: choice.id == (value ?? defaultValue)),
      ],
      BooleanOptionDescriptor(:final defaultValue) => [
        for (final on in [true, false])
          row(on ? strings.optionOn : strings.optionOff, on, selected: on == (value ?? defaultValue ?? false)),
      ],
    };
  }

  List<_Option> _modeOptions(Strings strings) {
    final runtime = _task.runtime;
    if (runtime == null) return const [];
    final plan = _task.config.planMode == true;
    final picked = _task.config.permissionMode;
    final RuntimeCapabilities(:permissionModes, :defaultPermissionMode, :planMode) = runtime.capabilities;
    return [
      (
        title: strings.permissionDefault,
        detail: defaultPermissionMode == null
            ? _modeHint(strings, null)
            : strings.permissionDefaultHint(_modeName(strings, defaultPermissionMode)),
        selected: !plan && picked == null,
        danger: false,
        onTap: () => _task.pickMode(null),
      ),
      for (final mode in permissionModes)
        (
          title: _modeName(strings, mode),
          detail: _modeHint(strings, mode),
          selected: !plan && mode == picked,
          danger: mode == PermissionMode.fullAccess,
          onTap: () => _task.pickMode(mode),
        ),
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

  static String _nameOf(Runtime runtime) => runtime.harness[0].toUpperCase() + runtime.harness.substring(1);

  static String? _modelOf(Runtime runtime, String? id) =>
      runtime.models.where((model) => model.id == id).firstOrNull?.label ?? id;

  static String _defaultModel(Strings strings, Runtime runtime) => switch (_modelOf(runtime, runtime.defaultModelId)) {
    null => strings.defaultModel,
    final name => strings.defaultModelNamed(name),
  };

  /// 各助手给深度起的编号不同，取值是同一套英文词。
  static String _optionKey(ModelOptionDescriptor option) =>
      const {'thinking', 'reasoning_effort'}.contains(option.id) ? 'effort' : option.id;

  static String _choiceName(Strings strings, SelectOptionDescriptor option, ModelOptionChoice choice) =>
      _optionKey(option) == 'effort' ? strings.effort(choice.id, choice.label) : choice.label;

  /// 一个模型选项现在的取值。
  static String _valueOf(Strings strings, ModelOptionDescriptor option, SessionConfig config) {
    final value = config.options?[option.id];
    return switch (option) {
      SelectOptionDescriptor(:final options, :final defaultValue) => switch (options
          .where((choice) => choice.id == (value ?? defaultValue))
          .firstOrNull) {
        null => strings.optionDefault,
        final choice => _choiceName(strings, option, choice),
      },
      BooleanOptionDescriptor(:final defaultValue) =>
        (value ?? defaultValue) == true ? strings.optionOn : strings.optionOff,
    };
  }

  /// 计划模式在权限文案里的名字。
  static const _plan = 'plan';

  static String _modeName(Strings strings, PermissionMode? mode) => strings.permissionMode(_key(mode));

  static String _modeHint(Strings strings, PermissionMode? mode) => strings.permissionHint(_key(mode));

  /// 不知道是哪一档时用文案里的 other。
  static String _key(PermissionMode? mode) => mode?.value.replaceAll('-', '_') ?? '';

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
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: color, borderRadius: TenonRadius.xl),
      child: Text(text, style: TextStyle(fontSize: 13, height: 1.4, color: context.colors.textPrimary)),
    ),
  );
}

/// 一项选择的当前值，点开换。
class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.labels,
    required this.value,
    required this.onTap,
    this.detail,
    this.danger = false,
  });

  final String label;

  /// 各行的标签。标签列放得下其中最长的单词，各行的值才能对齐。
  final List<String> labels;
  final String value;
  final String? detail;
  final bool danger;
  final VoidCallback? onTap;

  double _labelWidth(BuildContext context, TextStyle style) {
    final scaler = MediaQuery.textScalerOf(context);
    final painter = TextPainter(textDirection: Directionality.of(context), textScaler: scaler);
    var width = scaler.scale(64);
    for (final label in labels) {
      painter
        ..text = TextSpan(text: label, style: style)
        ..layout();
      width = max(width, painter.minIntrinsicWidth);
    }
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final labelStyle = DefaultTextStyle.of(context).style.copyWith(
      fontSize: 13,
      color: colors.textTertiary,
      // 系统开了粗体文字时 Text 会自动加粗，量宽度时要一致。
      fontWeight: MediaQuery.boldTextOf(context) ? FontWeight.bold : null,
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          spacing: 12,
          children: [
            SizedBox(
              width: _labelWidth(context, labelStyle),
              child: Text(label, style: labelStyle),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, color: danger ? colors.error : colors.textPrimary),
                  ),
                  if (detail case final detail?)
                    Text(detail, style: TextStyle(fontSize: 12, height: 1.4, color: colors.textSecondary)),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 16, color: colors.textTertiary),
          ],
        ),
      ),
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow(this.option);

  final _Option option;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (:title, :detail, :selected, :danger, :onTap) = option;
    return Semantics(
      selected: selected,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                Navigator.pop(context);
                onTap();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        color: onTap == null
                            ? colors.textTertiary
                            : danger
                            ? colors.error
                            : colors.textPrimary,
                      ),
                    ),
                    if (detail != null)
                      Text(detail, style: TextStyle(fontSize: 12.5, height: 1.4, color: colors.textSecondary)),
                  ],
                ),
              ),
              if (selected) Icon(Icons.check, size: 18, color: colors.accent),
            ],
          ),
        ),
      ),
    );
  }
}
