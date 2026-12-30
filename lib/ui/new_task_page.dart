import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/message_input.dart';
import '../state/new_task.dart';
import '../state/tasks.dart';
import '../state/uploads.dart';
import 'agent_picker.dart';
import 'app_shell.dart';
import 'card.dart';
import 'choose.dart';
import 'composer.dart';
import 'connection_notice.dart';
import 'directory_sheet.dart';
import 'line_icon.dart';
import 'note_reader.dart';
import 'place_icon.dart';
import 'project_face.dart';
import 'round_button.dart';
import 'session_page.dart';
import 'theme.dart';
import 'wall.dart';
import 'worktree_sheet.dart';

/// 新对话，和电脑首页同一套结构：中间是问候，底部是对话里的那个输入区，下沿多了电脑和项目。
class NewTaskPage extends StatefulWidget {
  const NewTaskPage(
    this.computers, {
    super.key,
    this.computer,
    this.projectId,
    this.noProject = false,
    this.group,
    this.main,
    this.source,
    this.card,
    this.prompt,
  });

  final Computers computers;
  final Computer? source;
  final SessionMention? card;
  final String? prompt;

  /// 先选好的电脑。
  final Computer? computer;

  /// 先选好的项目。从分组打开时是成员所在的项目，“无项目”为 null。
  final String? projectId;
  final bool noProject;

  /// 建好后加入的对话分组。
  final Group? group;
  final Session? main;

  @override
  State<NewTaskPage> createState() => _NewTaskPageState();
}

class _NewTaskPageState extends State<NewTaskPage> {
  /// 依次取：先选好的，首页选中的，写到一半的，第一台连着的。
  late final _picked = ValueNotifier<Computer>(() {
    final all = widget.computers.shown;
    return widget.computer ??
        all.where((item) => item.newTask.written).firstOrNull ??
        all.where((item) => item.status == ConnectionStatus.open).firstOrNull ??
        all.first;
  }());

  Computer get _computer => _picked.value;

  final _time = switch (DateTime.now().hour) {
    < 5 => 'night',
    < 12 => 'morning',
    < 18 => 'afternoon',
    _ => 'evening',
  };

  /// 建好了，还没进入。
  Session? _created;

  Computer? _bound;
  Computer get _origin => _bound ?? _computer;
  NewTask _draftOn(Computer c) {
    if (widget.card case final ref? when c == widget.source) return c.resourceTask(ref);
    return widget.main == null ? c.newTask : c.newTopic(widget.main!);
  }

  NewTask get _task => _draftOn(_computer);
  NewTask get _input => _draftOn(_origin);
  bool get _blocked => !_input.canUseOn(_computer);

  Listenable get _changes => Listenable.merge([widget.computers, _task, if (_bound != null) _input, _input.text]);

  /// 选的项目和 [NewTaskPage.group] 的成员不在一起时不能加入。
  bool get _joins {
    final tasks = Tasks(widget.computers.all);
    return tasks.accepts(widget.group!.id, tasks.folderOf(_computer, _task.project?.id));
  }

  @override
  void initState() {
    super.initState();
    _task.load();
    if (widget.card case final ref?) {
      if (widget.source != _computer) {
        _bound = widget.source;
        _input.load();
        _task.pickProject(widget.projectId);
      }
      _input.attach(ref, _bound == null ? widget.projectId : null, prompt: widget.prompt);
      if (_input.starting case final starting?) _enter(starting);
      return;
    }
    // 上次离开时还没建完，先等它，不换掉它的项目。
    if (_task.starting case final starting?) {
      _enter(starting);
    } else if (widget.group != null || widget.projectId != null || widget.noProject) {
      final keep = _task.written && widget.projectId == _task.projectId;
      _task.pickProject(widget.projectId, worktree: keep ? _task.worktree : null);
    } else if (!_task.written && _task.worktree != null) {
      _task.pickProject(_task.projectId);
    }
  }

  @override
  void dispose() {
    _picked.dispose();
    super.dispose();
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
    final created = await starting;
    if (widget.main != null) {
      if (created != null && mounted && ModalRoute.of(context)!.isCurrent && !AppShell.coveredOf(context)) {
        SessionPage.open(context, _computer, created, replace: true);
      }
      return;
    }
    _created = created;
    if (mounted && ModalRoute.of(context)!.isCurrent) _show();
  }

  void _show() {
    final created = _created;
    if (created == null || !mounted) return;
    // 从外壳打开，右栏只留新的对话。
    SessionPage.open(AppShell.of(context).context, _computer, created);
  }

  void _start() {
    if (_input.starting == null) {
      _enter(_input.start(target: _computer, group: widget.group != null && _joins ? widget.group : null));
    }
  }

  /// 写好的内容带到新选的电脑，照片和文件重新传。那边已经写了别的就各留各的。
  void _move(Computer next) {
    if (next == _computer) return;
    final from = _task;
    final to = _draftOn(next);
    if (_input.text.hasResources || _bound != null) {
      final origin = _origin;
      setState(() {
        _bound = next == origin ? null : origin;
        _picked.value = next;
      });
      to.load();
      return;
    }
    if (!to.written && to.worktree != null) to.pickProject(to.projectId);
    // 引用、文字附件和只剩 ID 的附件绑定原电脑，整份保留，避免换机后丢失或串用。
    if (!to.written &&
        !from.text.hasMentions &&
        from.uploads.files.every((file) => !file.isText && file.bytes.isNotEmpty)) {
      to.text.text = from.text.text;
      for (final UploadFile(:name, :bytes) in from.uploads.files) {
        to.uploads.add(UploadFile(name, bytes));
      }
      to.unattended = from.unattended;
      if (from.scratch) to.pickProject(null);
      from.unattended = false;
      from.text.clear();
      from.uploads.clear();
    }
    setState(() => _picked.value = next);
    to.load();
  }

  @override
  Widget build(BuildContext context) {
    final split = AppShell.splitOf(context);
    final screen = MediaQuery.of(context);
    final keyboard = screen.viewInsets.bottom;
    final height = screen.size.height - keyboard;
    final cramped = height < 240;
    // 小屏或字号很大时，键盘打开后收起下沿，把地方留给正文和提示。
    final tight = keyboard > 100 && height < screen.textScaler.scale(360);
    return Scaffold(
      body: Wall(
        shown: !split,
        child: SafeArea(
          bottom: false,
          child: ListenableBuilder(
            listenable: _changes,
            builder: (context, _) {
              final card = _input.text.card;
              final note = split && card?.kind == 'note' ? _origin.notes[card!.id] : null;
              return Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                          child: AppShell.backOf(context)
                              ? RoundButton(
                                  LineIcons.caretLeft,
                                  label: Strings.of(context).back,
                                  raised: true,
                                  onPressed: () => Navigator.maybePop(context),
                                )
                              : const SizedBox.square(dimension: 44),
                        ),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, box) => Column(
                              children: [
                                Expanded(child: _greeting(context)),
                                // 小屏加大字号时放不下，滚动着看，先露出按钮。
                                ConstrainedBox(
                                  constraints: BoxConstraints(maxHeight: box.maxHeight),
                                  child: SingleChildScrollView(
                                    reverse: true,
                                    // 上边留出卡片的阴影，键盘收起时底部是系统的横条，可以贴近一些。
                                    padding: EdgeInsets.symmetric(horizontal: context.chatInset(box.maxWidth))
                                        .copyWith(top: 12, bottom: max(8, screen.padding.bottom - 4)),
                                    child: _bottom(context, cramped: cramped, tight: tight),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (note != null)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: NoteReader(
                          widget.computers,
                          _origin,
                          note,
                          key: ValueKey(note.id),
                          pending: null,
                          split: true,
                          preview: true,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 只占剩下的地方，放不下时缩小，不和输入区争。
  Widget _greeting(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Semantics(
          header: true,
          child: Text(
            widget.main == null ? Strings.of(context).greeting(_time) : Strings.of(context).mentionNewTopic,
            style: context.sizes.page(context.colors.textPrimary),
          ),
        ),
      ),
    ),
  );

  Widget _bottom(BuildContext context, {required bool cramped, required bool tight}) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final NewTask(:text, :uploads) = _input;
    final NewTask(:failure, :interrupted, :loadError, :runtime, :checking) = _task;
    final starting = _task.starting != null || _input.starting != null;
    final main = _task.main;
    final remote = main?.remote != null;
    final many = widget.computers.all.length > 1;
    final gap = main == null ? 48.0 : 0.0;
    // 留下图标和两个短名称的空间，权限文字过长时也能在一行里选项目。
    final minPlaceWidth = main != null ? 0.0 : (many ? 126.0 : 72.0);
    final choices = _NewChoices(_task, _changes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        if (_computer.outdated)
          _Notice(strings.pagingUpgrade(_computer.host.name), colors.waitingSurface)
        else if (_computer.showOffline)
          CardBox(child: ConnectionNotice(_computer, page: 'new_chat'))
        else if (_computer.usable && main != null && !_task.supportsTopic)
          _Notice(strings.topicUpgrade, colors.waitingSurface),
        if (_task.awaitingRemote && _computer.usable)
          _Notice(remoteProblem(strings, _computer)!, colors.waitingSurface)
        else if (interrupted && !_computer.buffering)
          _Notice(strings.newTaskInterrupted, colors.waitingSurface)
        else if (failure != null)
          _Notice(strings.newTaskFailed(_describe(strings, failure)), colors.errorSurface),
        if (!remote && loadError != null)
          _Notice(strings.assistantsFailed('$loadError'), colors.errorSurface)
        else if (!remote && !starting && _computer.usable && runtime == null && _task.remote != null)
          _Notice(
            remoteProblem(strings, _computer) ?? strings.remoteMissing,
            colors.waitingSurface,
            onTap: _chooseAgent,
          )
        else if (!remote && !starting && _computer.usable && runtime == null && !checking) ...[
          _Notice(strings.noUsableAssistant, colors.waitingSurface, onTap: _chooseAgent),
          CardBox(child: AgentSetup(_task)),
        ],
        if (main == null && _computer.usable && _computer.sessions != null && _task.projects.isEmpty && !_task.scratch)
          switch (addProjectProblem(strings, _computer)) {
            null => _Notice(strings.noProjectsHint, colors.waitingSurface, onTap: starting ? null : _addProject),
            final problem => _Notice(strings.noProjectsBlocked(problem), colors.waitingSurface),
          },
        if (widget.group case Group(:final name) when _computer.organizable)
          _Notice(_joins ? strings.groupJoins(name) : strings.groupJoinsNot(name), Colors.transparent),
        if (_blocked)
          _Notice(strings.resourceHost(_origin.host.name), colors.waitingSurface, onTap: () => _move(_origin)),
        Composer(
          _origin,
          choices,
          draft: text,
          uploads: uploads,
          hint: _computer.showOffline ? strings.inputHintOffline : strings.newTaskHint,
          task: _input,
          otherComputer: _blocked,
          sending: starting,
          cramped: cramped,
          onSend: () => !_blocked && _input.ready ? _start : null,
          onAgent: remote || _blocked ? null : _chooseAgent,
          noAgent: checking ? strings.loadingAssistants : strings.notChosen,
          locked: starting || _blocked,
          rim: tight
              ? null
              : Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: LayoutBuilder(
                    builder: (context, box) => Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      spacing: gap,
                      children: [
                        if (runtime != null)
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: max(0, box.maxWidth - gap - minPlaceWidth)),
                            child: PermissionButton(choices, enabled: !starting && !_blocked),
                          ),
                        Flexible(
                          child: main == null
                              ? _place(strings, many: many, enabled: !starting)
                              : TextButton(
                                  onPressed: () => Navigator.maybePop(context),
                                  child: Text(
                                    main.title ?? strings.untitledTask,
                                    style: context.sizes.meta(colors.textSecondary),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
        if (text.card case final ref? when ref.startsTodo && _origin.todos[ref.id]?.projectId == null)
          Text(strings.todoGlobalHint, textAlign: TextAlign.center, style: context.sizes.meta(colors.textSecondary)),
      ],
    );
  }

  /// 在哪台电脑的哪个项目里聊，点开一起选。只有一台电脑时只显示项目。
  Widget _place(Strings strings, {required bool many, required bool enabled}) {
    final size = context.sizes.icon;
    final project = _task.scratch
        ? LineIcon(LineIcons.chatCircle, size: size, color: context.colors.textSecondary)
        : ProjectIcon(_task.project, image: _computer.imageOf(_task.project), open: false);
    return _PlaceButton(
      many ? '${strings.computer} ${_computer.host.name}${strings.listSeparator}${strings.project}' : strings.project,
      _task.scratch ? strings.noProject : _task.project?.name ?? strings.chooseProject,
      computer: many ? _computer : null,
      icon: _task.worktree == null
          ? project
          : Stack(
              clipBehavior: Clip.none,
              children: [
                project,
                Positioned(
                  right: -4,
                  bottom: -5,
                  child: DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, color: context.colors['surface.tray']),
                    child: LineIcon(
                      LineIcons.gitBranch,
                      size: size * 0.68,
                      color: context.colors.link,
                      semanticLabel: strings.worktreeCreate,
                    ),
                  ),
                ),
              ],
            ),
      onTap: enabled ? () => _choosePlace(strings, many: many) : null,
    );
  }

  /// 换电脑时不收起，下面接着列出那台的项目。
  void _choosePlace(Strings strings, {required bool many}) => choose(
    context,
    strings.project,
    () => const [],
    extraRows: (sheet) => [
      OptionRow(_noProject(strings), icon: LineIcons.chatCircle),
      for (final project in _task.projects) _projectRow(sheet, strings, project),
    ],
    listenable: Listenable.merge([
      _picked,
      _input,
      widget.computers,
      for (final computer in widget.computers.shown) computer.newTask,
    ]),
    header: many
        ? () => [
            OptionTitle(strings.computer),
            for (final computer in widget.computers.shown)
              OptionRow(
                _computerOption(strings, computer),
                leading: PlaceIcon.computer(computer, size: context.sizes.iconToolbar),
                close: false,
              ),
            const OptionDivider(),
          ]
        : null,
    footer: _addRow,
  );

  void _chooseAgent() => chooseAgent(
    context,
    _computer,
    id: _task.runtime?.id,
    remote: _task.remote,
    task: _task,
    onPick: (runtime, remote) => _task.pickRuntime(runtime.id, remote),
  );

  Option _computerOption(Strings strings, Computer computer) => (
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
    onTap: computer.usable ? () => _move(computer) : null,
  );

  Option _noProject(Strings strings) => (
    title: strings.noProject,
    detail: strings.noProjectHint,
    selected: _task.scratch,
    danger: false,
    onTap: () => _task.pickProject(null),
  );

  Widget _projectRow(BuildContext sheet, Strings strings, Project project) {
    final task = _task;
    final computer = _computer;
    final selected = task.project?.id == project.id;
    final active = selected ? task.worktree : null;
    final row = OptionRow((
      title: project.name,
      detail: project.path,
      selected: selected,
      danger: false,
      onTap: () => task.pickProject(project.id, worktree: active),
    ), leading: ProjectIcon(project, image: computer.imageOf(project), open: false));
    if (active == null &&
        (project.repository?.root != project.path || !computer.client.supports((f) => f.sessionWorktree))) {
      return row;
    }
    return Row(
      children: [
        Expanded(child: row),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: IconButton(
            tooltip: strings.worktreeMore(project.name),
            icon: LineIcon(
              active == null ? LineIcons.dotsThree : LineIcons.gitBranch,
              color: active == null ? context.colors.textSecondary : context.colors.link,
            ),
            onPressed: () async {
              final result = await showWorktreeSheet(sheet, computer, project, active);
              if (result == null || !sheet.mounted || !mounted || computer != _computer || task.starting != null) {
                return;
              }
              if (!task.projects.any((p) => p.id == project.id)) return;
              task.pickProject(project.id, worktree: result.value);
              Navigator.pop(sheet);
            },
          ),
        ),
      ],
    );
  }

  /// 项目列表下面的“添加项目”，做不了时写明原因。
  Widget _addRow() {
    final strings = Strings.of(context);
    final problem = addProjectProblem(strings, _computer);
    return OptionRow((
      title: strings.addProject,
      detail: problem,
      selected: false,
      danger: false,
      onTap: problem == null ? _addProject : null,
    ), icon: LineIcons.folderPlus);
  }

  Future<void> _addProject() async {
    final task = _task;
    final project = await showDirectorySheet(context, _computer);
    if (project != null) task.pickProject(project.id);
  }

  static String _describe(Strings strings, Object failure) => switch (failure) {
    RequestFailed(:final error) => worktreeFailure(strings, error) ?? agentFailure(strings, error) ?? '$failure',
    _ => '$failure',
  };
}

/// 新对话的选择都在创建时带上，不用说明什么时候生效。
class _NewChoices extends ComposerChoices {
  const _NewChoices(this.task, this.changes);

  final NewTask task;

  @override
  final Listenable changes;

  @override
  Runtime? get runtime => task.runtime;

  @override
  String? get remoteName => task.remoteName;

  @override
  SessionConfig get config => task.config;

  @override
  void configure(SessionConfig config) => task.configure(config);

  @override
  bool get showUnattended => task.main == null;

  @override
  bool get unattended => task.unattended;

  @override
  String unattendedHint(Strings strings) => strings.unattendedNewHint;

  @override
  Future<void> Function(bool enabled) get onUnattended =>
      (enabled) async => task.unattended = enabled;
}

/// 输入区下沿的电脑和项目，点开换。
class _PlaceButton extends StatelessWidget {
  const _PlaceButton(this.label, this.value, {required this.computer, required this.icon, required this.onTap});

  final String label;
  final String value;
  final Computer? computer;
  final Widget icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final size = context.sizes.icon;
    final computer = this.computer;
    final style = context.sizes.ui(colors.textSecondary);
    final em = MediaQuery.textScalerOf(context).scale(style.fontSize!);
    const gap = 4.0;
    const arrow = 14.0;
    Widget name(String text) => Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        borderRadius: TenonRadius.md,
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: LayoutBuilder(
            builder: (context, box) {
              // 空间不足时先收起箭头，再缩短名称，保留两个图标。
              final available = box.maxWidth - size - gap - (computer == null ? 0 : size + 2 * gap);
              const arrowWidth = arrow + gap + 6;
              final showArrow = available >= (computer == null ? 3 : 5) * em + arrowWidth;
              final names = max(0.0, available - (showArrow ? arrowWidth : 0));
              return Row(
                mainAxisSize: MainAxisSize.min,
                spacing: gap,
                children: [
                  if (computer != null) ...[
                    PlaceIcon.computer(computer, size: size),
                    Flexible(child: ExcludeSemantics(child: name(computer.host.name))),
                  ],
                  icon,
                  if (computer == null)
                    Flexible(child: name(value))
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: names - min(2 * em, names / 2)),
                      child: name(value),
                    ),
                  if (showArrow)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: LineIcon(LineIcons.caretDown, size: arrow, color: colors.textTertiary),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text, this.color, {this.onTap});

  final String text;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: CardBox(
      child: InkWell(
        onTap: onTap,
        child: Ink(
          color: color,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Text(text, style: context.sizes.meta(context.colors.textPrimary)),
        ),
      ),
    ),
  );
}
