import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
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
import 'place_icon.dart';
import 'round_button.dart';
import 'session_page.dart';
import 'theme.dart';
import 'wall.dart';

/// 新对话，和电脑首页同一套结构：中间是问候，底部是对话里的那个输入区，下沿多了电脑和项目。
class NewTaskPage extends StatefulWidget {
  const NewTaskPage(this.computers, {super.key, this.computer, this.projectId, this.group, this.main});

  final Computers computers;

  /// 先选好的电脑。
  final Computer? computer;

  /// 先选好的项目。从分组打开时是成员所在的项目，“无项目”为 null。
  final String? projectId;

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

  NewTask get _task => widget.main == null ? _computer.newTask : _computer.newTopic(widget.main!);

  Listenable get _changes => Listenable.merge([widget.computers, _task]);

  /// 选的项目和 [NewTaskPage.group] 的成员不在一起时不能加入。
  bool get _joins {
    final tasks = Tasks(widget.computers.all);
    return tasks.accepts(widget.group!.id, tasks.folderOf(_computer, _task.project?.id));
  }

  @override
  void initState() {
    super.initState();
    _task.load();
    // 上次离开时还没建完，先等它，不换掉它的项目。
    if (_task.starting case final starting?) {
      _enter(starting);
    } else if (widget.group != null || widget.projectId != null) {
      _task.pickProject(widget.projectId);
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
    if (_task.starting == null) _enter(_task.start(group: widget.group != null && _joins ? widget.group : null));
  }

  /// 写好的内容带到新选的电脑，照片和文件重新传。那边已经写了别的就各留各的。
  void _move(Computer next) {
    if (next == _computer) return;
    final from = _task;
    final to = next.newTask;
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
        child: ColoredBox(
          // 分栏时外壳已经垫了一层。
          color: split ? Colors.transparent : context.colors.underText,
          child: SafeArea(
            bottom: false,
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
                  child: ListenableBuilder(
                    listenable: _changes,
                    builder: (context, _) => LayoutBuilder(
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
                ),
              ],
            ),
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
    final NewTask(:text, :uploads, :failure, :interrupted, :loadError, :runtime, :checking) = _task;
    final starting = _task.starting != null;
    final main = _task.main;
    final remote = main?.remote != null;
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
        // 引用标签和超长提示跟着正文变。
        ListenableBuilder(
          listenable: text,
          builder: (context, _) => Composer(
            _computer,
            choices,
            draft: text,
            uploads: uploads,
            hint: _computer.showOffline ? strings.inputHintOffline : strings.newTaskHint,
            task: _task,
            sending: starting,
            cramped: cramped,
            onSend: () => _task.ready ? _start : null,
            onAgent: remote ? null : _chooseAgent,
            noAgent: checking ? strings.loadingAssistants : strings.notChosen,
            locked: starting,
            rim: tight
                ? null
                : Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    // 只占一行，放不下时省略项目名称。
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (runtime != null) PermissionButton(choices, enabled: !starting),
                        Flexible(
                          child: main == null
                              ? _place(strings, enabled: !starting)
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
      ],
    );
  }

  /// 在哪台电脑的哪个项目里聊，点开一起选。电脑只放图标，只有一台时不放。
  Widget _place(Strings strings, {required bool enabled}) {
    final size = context.sizes.icon;
    final many = widget.computers.all.length > 1;
    return _PlaceButton(
      many ? '${strings.computer} ${_computer.host.name}${strings.listSeparator}${strings.project}' : strings.project,
      _task.scratch ? strings.noProject : _task.project?.name ?? strings.chooseProject,
      icons: [
        if (many) PlaceIcon.computer(_computer, size: size),
        _task.scratch
            ? LineIcon(LineIcons.chatCircle, size: size, color: context.colors.textSecondary)
            : PlaceIcon(_task.project?.icon, fallback: 'folder', size: size),
      ],
      onTap: enabled ? () => _choosePlace(strings, many: many) : null,
    );
  }

  /// 换电脑时不收起，下面接着列出那台的项目。
  void _choosePlace(Strings strings, {required bool many}) => choose(
    context,
    strings.project,
    () => _projectOptions(strings),
    listenable: Listenable.merge([
      _picked,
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

  List<Option> _projectOptions(Strings strings) => [
    (
      title: strings.noProject,
      detail: strings.noProjectHint,
      selected: _task.scratch,
      danger: false,
      onTap: () => _task.pickProject(null),
    ),
    for (final Project(:id, :name, :path) in _task.projects)
      (title: name, detail: path, selected: id == _task.project?.id, danger: false, onTap: () => _task.pickProject(id)),
  ];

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
    RequestFailed(:final error) => agentFailure(strings, error) ?? '$failure',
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
  const _PlaceButton(this.label, this.value, {required this.icons, required this.onTap});

  final String label;
  final String value;
  final List<Widget> icons;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        borderRadius: TenonRadius.md,
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              ...icons,
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.sizes.ui(colors.textSecondary),
                ),
              ),
              LineIcon(LineIcons.caretDown, size: 14, color: colors.textTertiary),
            ],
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
