import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart' show RelayTier;

import '../connection/daemon_client.dart';
import '../connection/dial.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/needs_you.dart';
import '../state/tasks.dart';
import '../state/view_settings.dart';
import 'app_shell.dart';
import 'avatar_set.dart';
import 'confirm.dart';
import 'connection_notice.dart';
import 'fold.dart';
import 'item_rows.dart' show Spinner;
import 'directory_sheet.dart';
import 'domo_page.dart';
import 'edge_fade.dart';
import 'harness_mark.dart';
import 'line_icon.dart';
import 'needs_you_row.dart';
import 'new_task_page.dart';
import 'place_icon.dart';
import 'project_face.dart';
import 'section.dart';
import 'session_list_page.dart';
import 'session_page.dart';
import 'snooze.dart';
import 'swipe_actions.dart';
import 'tall_row.dart';
import 'task_menus.dart';
import 'task_row.dart';
import 'theme.dart';

/// 末尾能原处展开的两项。
enum _Foot { snoozed, earlier }

/// 侧栏的内容：标题、视图切换和对话列表。直接放在背景上，外面给出 [Wall]。
///
/// Domo 派出的在 `domo_tasks_page.dart`。
class SessionsPage extends StatefulWidget {
  const SessionsPage(this.computers, {super.key});

  final Computers computers;

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> with SingleTickerProviderStateMixin {
  /// 列表先显示这么多条，其余点“再显示”。
  static const _visible = 5;

  /// Domo 的话题先显示这么多个。
  static const _visibleTopics = 3;

  /// 展开和收起时最多排这么多行。
  static const _movingRows = 40;

  /// 第一层图标和头像的左缘。
  static const _start = 16.0;

  /// 展开了子对话的对话，点过“再显示”的列表，和“需要你”。
  final _expanded = <String>{};
  _Foot? _foot;

  /// 正在展开或收起的几处。只在这段时间包进 [Fold]，平时各行直接放在列表里，看不见的不排版。
  final _moving = <String>{};

  /// 换视图时列表淡入。
  late final _switching = AnimationController(vsync: this, value: 1);

  /// 滑开的那一行。
  final _swiped = ValueNotifier<String?>(null);

  /// 每次重画都重新归类。
  late Tasks _tasks;

  /// 下一次重新归类：每分钟一次，让相对时间和“今天”跟着走，有提醒先到期就提前。电脑不通知提醒到期。
  Timer? _clock;

  /// App 在后台时计时会停，回来后立即重新归类。
  late final AppLifecycleListener _lifecycle;

  ViewSettings get _view => widget.computers.view;
  TaskMenus get _menus => TaskMenus(context, _tasks);

  /// 每一层的缩进。没有图标的标题只让里面的内容缩进半层。
  double get _step => context.sizes.indent;
  double get _half => _step / 2;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onShow: _refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _clock?.cancel();
    _lifecycle.dispose();
    _swiped.dispose();
    _switching.dispose();
    super.dispose();
  }

  void _move(String key) {
    if (foldTime(context) > Duration.zero) setState(() => _moving.add(key));
  }

  void _toggle(String key) {
    _move(key);
    setState(() => _expanded.remove(key) || _expanded.add(key));
  }

  /// 收起的状态记在 [ViewSettings] 里的几处。
  void _toggleFolded(String key) {
    _move(key);
    _view.toggle(key);
  }

  /// [rows] 按 [open] 展开或收起。同一个 [key] 分在几处时用 [part] 区分。
  List<Widget> _fold(String key, bool open, List<Widget> Function() rows, {String part = ''}) => !_moving.contains(key)
      ? [if (open) ...rows()]
      : [
          Fold(
            key: ValueKey('fold:$key:$part'),
            open: open,
            appear: true,
            onEnd: () {
              if (_moving.remove(key)) setState(() {});
            },
            // 点的那一行在画面里，后面的看不见，动完再放。
            builder: (_) =>
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows().take(_movingRows).toList()),
          ),
        ];

  @override
  Widget build(BuildContext context) {
    _tasks = widget.computers.tasks();
    const minute = Duration(minutes: 1);
    final reminder = _tasks.nextReminder?.difference(_tasks.now) ?? minute;
    _clock?.cancel();
    _clock = Timer(reminder < minute ? reminder : minute, _refresh);

    final strings = Strings.of(context);
    final activity = _view.activity;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final split = AppShell.splitOf(context);
    void show({required bool activity}) {
      if (_view.activity == activity) return;
      if (_foot == _Foot.earlier) _foot = null;
      _switching
        ..duration = foldTime(context)
        ..forward(from: 0);
      _view.activity = activity;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: PageTitle(strings.tasks),
                ),
              ),
              Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    top: 5,
                    bottom: 5,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: context.colors['wall.field'], borderRadius: TenonRadius.full),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _segment(LineIcons.folder, strings.byFolder, !activity, () => show(activity: false)),
                      _segment(LineIcons.pulse, strings.byActivity, activity, () => show(activity: true)),
                    ],
                  ),
                ],
              ),
              if (_tasks.shown.any((computer) => computer.client.supports((features) => features.sessionManagement)))
                IconButton(
                  tooltip: strings.archivedTasks,
                  onPressed: () => AppShell.open(context, SessionListPage(widget.computers, archived: true)),
                  icon: LineIcon(LineIcons.archive, size: context.sizes.iconToolbar),
                  style: IconButton.styleFrom(
                    fixedSize: const Size.square(44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: context.colors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: NotificationListener<ScrollStartNotification>(
            onNotification: (_) {
              _swiped.value = null;
              return false;
            },
            child: EdgeFade(
              bottom: (0, bottom + 24),
              child: FadeTransition(
                opacity: _switching,
                child: Material(
                  type: MaterialType.transparency,
                  child: ListView(
                    // 单列时最后一行要能滚到悬浮按钮上面。
                    padding: EdgeInsets.only(bottom: bottom + (split ? 24 : 84)),
                    children: [
                      for (final computer in _tasks.shown)
                        if (computer.status == ConnectionStatus.open && !computer.healthy)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            child: ConnectionNotice(computer, page: 'chats'),
                          ),
                      DomoHeader(widget.computers, empty: _tasks.agents.isEmpty),
                      if (_tasks.agents.isNotEmpty) ...[
                        for (final agent in _tasks.agents) ..._task(strings, agent, _start),
                        _line,
                      ],
                      // 还没有对话时也列出电脑和项目，从那里添加项目、新建对话。
                      ...activity ? _byActivity(strings) : _byFolder(strings),
                      if (_tasks.listed.isEmpty &&
                          _tasks.shown.any(
                            (computer) =>
                                !computer.blocked &&
                                (computer.sessions != null ||
                                    computer.status == ConnectionStatus.open ||
                                    activity && computer.buffering),
                          ) &&
                          (activity || _tasks.shown.every((computer) => computer.newTask.projects.isEmpty)))
                        EmptyHint(
                          strings.noTasks,
                          split ? strings.noTasksHintSplit : strings.noTasksHint,
                          loading: _tasks.shown.any((computer) => computer.loading && !computer.showOffline),
                        ),
                      ..._footer(strings),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 胶囊看上去高 34，每段的点击范围是 44 × 44。
  Widget _segment(LineIconData icon, String label, bool on, VoidCallback onTap) {
    final colors = context.colors;
    return Semantics(
      button: true,
      label: label,
      selected: on,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox.square(
            dimension: 44,
            child: AnimatedContainer(
              duration: foldTime(context),
              margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
              decoration: BoxDecoration(
                borderRadius: TenonRadius.full,
                color: on ? colors['wall.selected'] : Colors.transparent,
              ),
              alignment: Alignment.center,
              child: LineIcon(icon, size: context.sizes.icon, color: on ? colors.link : colors.textSecondary),
            ),
          ),
        ),
      ),
    );
  }

  Widget get _line => Divider(height: 13, thickness: 1, color: context.colors['wall.line']);

  /// 需要你和全局置顶，然后是跨电脑的项目分组和各台电脑。
  List<Widget> _byFolder(Strings strings) {
    final needs = needsYou(_tasks);
    final open = _expanded.contains('needs');
    return [
      if (needs.isNotEmpty) ...[
        ListRow(
          x: _start,
          icon: LineIcon(LineIcons.warningCircle, size: context.sizes.icon, color: context.colors.waiting),
          title: strings.needsCount(needs.length),
          style: context.sizes.ui(context.colors.waiting, weight: FontWeight.w600),
          open: open,
          onTap: () => _toggle('needs'),
        ),
        ..._fold('needs', open, () => [for (final entry in needs) _need(entry)]),
      ],
      for (final task in _tasks.pinned) ..._task(strings, task, _start, note: folderName(strings, task), pinned: true),
      if (_tasks.spread case final groups when groups.isNotEmpty) ...[
        const SizedBox(height: 8),
        for (final group in groups) ..._projectGroup(strings, group),
      ],
      for (final computer in _tasks.shown) ..._computer(strings, computer),
    ];
  }

  Widget _need(NeedsYou entry) {
    final row = NeedsYouRow(entry);
    if (!entry.failed || !TaskMenus.canMarkRead(entry.task)) return row;
    return RowInk(side: AppShell.sideOf(context), onLongPress: () => _menus.readMenu(entry.task), child: row);
  }

  /// 按钮的透明点击区延伸到首行上缘，标题仍沿用其他分区的间距。
  List<Widget> _review(Strings strings, List<Task> tasks, List<Widget> rows) {
    if (rows.isEmpty) return [];
    final section = _section(strings.toReview, rows);
    return [
      Stack(
        children: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: section.take(2).toList()),
          Positioned(
            right: _start,
            top: 0,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.only(top: 8),
                alignment: Alignment.topRight,
                minimumSize: const Size(44, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => _menus.markRead(tasks, refresh: _refresh),
              child: Text(
                strings.readAll,
                semanticsLabel: strings.markAllRead,
                style: context.sizes.meta(context.colors.link),
              ),
            ),
          ),
        ],
      ),
      ...section.skip(2),
    ];
  }

  /// 一个分区，没有内容时不显示。
  List<Widget> _section(String title, List<Widget> rows, {Color? color}) => [
    if (rows.isNotEmpty) ...[
      Padding(
        padding: const EdgeInsets.fromLTRB(_start, 8, _start, 4),
        child: Text(title, style: context.sizes.meta(color ?? context.colors.textSecondary, weight: FontWeight.w600)),
      ),
      ...rows,
    ],
  ];

  Map<TaskPlace, List<Task>> get _places => _tasks.byActivity(_view.range, reviewing: AppShell.of(context).reviewing);

  List<Widget> _byActivity(Strings strings) {
    final needs = needsYou(_tasks);
    final places = _places;
    final review = places[TaskPlace.review] ?? const <Task>[];
    final running = places[TaskPlace.running] ?? const <Task>[];
    List<Widget> rows(Iterable<Task> tasks, {bool pinned = false}) => [
      for (final task in tasks) ..._task(strings, task, _start, pinned: pinned),
    ];
    return [
      ..._section('${strings.needsYou} ${needs.length}', [
        for (final entry in needs) _need(entry),
      ], color: context.colors.waiting),
      ..._section(strings.pinned, rows(_tasks.pinned.where((task) => !task.needsUser), pinned: true)),
      ..._review(strings, review, rows(review)),
      ..._section(
        strings.runningCount(running.length),
        _limited(strings, running, 'running', _start + context.sizes.avatar + tallGap, (task) => rows([task])),
      ),
      ..._section(strings.recentRangeOption(_view.range.name), rows(places[TaskPlace.recent] ?? const [])),
    ];
  }

  /// “稍后提醒”和“更早”在原处展开。
  List<Widget> _footer(Strings strings) {
    final colors = context.colors;
    final earlier = _view.activity ? _places[TaskPlace.earlier] ?? const <Task>[] : const <Task>[];
    final style = context.sizes.ui(colors.textSecondary);
    Widget icon(LineIconData icon) => LineIcon(icon, size: context.sizes.icon, color: colors.textTertiary);
    List<Widget> item(_Foot item, LineIconData mark, String title, List<Task> tasks, List<Widget> Function(Task) row) =>
        [
          if (tasks.isNotEmpty) ...[
            ListRow(
              x: _start,
              icon: icon(mark),
              title: title,
              style: style,
              open: _foot == item,
              trailing: [RowNote('${tasks.length}')],
              onTap: () {
                if (_foot case final old?) _move('foot:${old.name}');
                _move('foot:${item.name}');
                setState(() => _foot = _foot == item ? null : item);
              },
            ),
            ..._fold('foot:${item.name}', _foot == item, () => [for (final task in tasks) ...row(task)]),
          ],
        ];
    final rows = [
      ...item(_Foot.snoozed, LineIcons.alarm, strings.snooze, _tasks.snoozed, (task) {
        final at = DateTime.fromMillisecondsSinceEpoch(task.session.snoozedUntil!);
        return _task(strings, task, _start, tall: true, time: snoozeText(strings, at, _tasks.now));
      }),
      ...item(_Foot.earlier, LineIcons.clock, strings.earlier, earlier, (task) => _task(strings, task, _start)),
    ];
    return [
      if (rows.isNotEmpty) ...[const SizedBox(height: 8), _line, ...rows],
    ];
  }

  List<Widget> _computer(Strings strings, Computer computer) {
    final colors = context.colors;
    final key = 'computer:${computer.host.id}';
    final open = !_view.folded(key);
    final (:pins, :groups, :folders) = _tasks.on(computer);
    final urgent = Tasks.mostUrgent([
      ...pins,
      for (final group in groups) ...group.all,
      for (final folder in folders) ...folder.all,
    ]);
    return [
      const SizedBox(height: 8),
      ListRow(
        key: ValueKey('row:$key'),
        x: _start,
        icon: PlaceIcon.computer(computer, size: context.sizes.icon),
        title: computer.host.name,
        style: context.sizes.title(colors.textPrimary),
        open: open,
        dim: computer.showOffline && !computer.blocked,
        trailing: [
          if (computer.buffering) TickerMode(enabled: !MediaQuery.disableAnimationsOf(context), child: const Spinner()),
          if (computer.status == ConnectionStatus.untrusted)
            Flexible(
              child: TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () => resolveUnpaired(context, widget.computers, computer),
                child: Text(strings.needsPairing, style: context.sizes.meta(colors.link)),
              ),
            )
          else
            RowNote(switch (computer.status) {
              ConnectionStatus.incompatible => strings.stateIncompatible,
              ConnectionStatus.open => switch (computer.client.transport) {
                Transport.direct when computer.viaTailscale => strings.awayViaTs,
                Transport.assist => strings.awayViaAssist,
                Transport.webrtc => strings.linkWebRtc,
                Transport.relay when computer.client.ordinary => strings.linkOrdinary,
                Transport.relay when computer.client.relayTier == RelayTier.full => strings.linkFull,
                Transport.relay => strings.linkRelay,
                _ => strings.linkDirect,
              },
              _ => computer.showOffline ? strings.statusOffline : strings.statusConnecting,
            }),
          if (!open && urgent != TaskStatus.idle) StatusMark(urgent),
          _action(LineIcons.folderPlus, strings.addProjectOn(computer.host.name), () => _addProject(computer)),
        ],
        onTap: () => _toggleFolded(key),
        onLongPress: () => _menus.computer(widget.computers, computer),
      ),
      ..._fold(
        key,
        open,
        () => [
          for (final task in pins) ..._task(strings, task, _start, note: folderName(strings, task), pinned: true),
          for (final group in groups) ..._projectGroup(strings, group),
          if (pins.isNotEmpty || groups.isNotEmpty) const SizedBox(height: 8),
          ..._folders(strings, folders, _start),
        ],
      ),
    ];
  }

  /// 行尾的按钮。图标和其他行的行尾对齐，点击范围向左伸。
  Widget _action(LineIconData icon, String tooltip, VoidCallback onPressed) => IconButton(
    onPressed: onPressed,
    tooltip: tooltip,
    alignment: Alignment.centerRight,
    padding: EdgeInsets.zero,
    icon: LineIcon(icon, size: context.sizes.icon),
    style: IconButton.styleFrom(
      fixedSize: Size(44, max(44, context.sizes.row)),
      foregroundColor: context.colors.textSecondary,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  );

  /// 添加后接着在里面新建对话，和桌面一致。
  Future<void> _addProject(Computer computer) async {
    final project = await showDirectorySheet(context, computer);
    if (project != null && mounted) _newTask(computer, project.id);
  }

  void _newTask(Computer computer, String projectId) =>
      AppShell.open(context, NewTaskPage(widget.computers, computer: computer, projectId: projectId));

  /// 项目分组，先是成员在不同项目里的对话分组，然后是各个项目。
  List<Widget> _projectGroup(Strings strings, ProjectGroup group) {
    final x = _start + _half;
    final key = 'group:${group.id}';
    final computers = {for (final folder in group.folders) folder.computer};
    return _group(
      key: key,
      name: group.name,
      count: group.folders.length,
      tasks: group.all,
      x: _start,
      dim: computers.every((computer) => computer.showOffline),
      onLongPress: computers.any((computer) => computer.organizable)
          ? () => _menus.projectGroup(widget.computers, group)
          : null,
      rows: () => [
        for (final chat in group.chats) ..._chatGroup(strings, chat, key, x, placed: true),
        ..._folders(strings, group.folders, x, spread: group.spread),
      ],
    );
  }

  /// 展开的项目后面留空。
  List<Widget> _folders(Strings strings, List<Folder> folders, double x, {bool spread = false}) => [
    for (final folder in folders) ...[
      ..._folder(strings, folder, x, spread: spread),
      if (folder != folders.last)
        ..._fold(folder.key, !_view.folded(folder.key), () => const [SizedBox(height: 8)], part: 'gap'),
    ],
  ];

  /// [spread] 是所在分组跨了电脑，行尾写明在哪台。
  List<Widget> _folder(Strings strings, Folder folder, double x, {required bool spread}) {
    final Folder(:computer, :project, :pins, :chats, :tasks, :key) = folder;
    final open = !_view.folded(key);
    final urgent = Tasks.mostUrgent(folder.all);
    final inner = x + _step;
    return [
      ListRow(
        key: ValueKey('row:$key'),
        x: x,
        icon: ProjectIcon(project, image: computer.imageOf(project), open: open),
        title: project?.name ?? strings.noProject,
        style: context.sizes.ui(context.colors.textPrimary),
        open: open,
        dim: computer.showOffline,
        trailing: [
          if (spread) RowNote(computer.host.name),
          if (!open && urgent != TaskStatus.idle) StatusMark(urgent),
          if (project != null) _action(LineIcons.plus, strings.newChatInProject, () => _newTask(computer, project.id)),
        ],
        onTap: () => _toggleFolded(key),
        onLongPress: _menus.folder(widget.computers, folder),
      ),
      ..._fold(
        key,
        open,
        () => [
          for (final task in pins) ..._task(strings, task, inner, pinned: true),
          for (final chat in chats) ..._chatGroup(strings, chat, key, inner),
          // 在进行和等处理的不收起。
          ..._limited(strings, tasks, key, inner, (task) => _task(strings, task, inner), keep: (task) => task.busy),
          if (folder.all.isEmpty && !folder.moved && !computer.blocked) _hint(strings.noTasks, inner + _step),
        ],
      ),
    ];
  }

  Widget _hint(String text, double x, {VoidCallback? onTap}) => RowInk(
    side: AppShell.sideOf(context),
    onTap: onTap,
    child: Container(
      constraints: BoxConstraints(minHeight: context.sizes.row),
      padding: EdgeInsets.only(left: x, right: 16),
      alignment: Alignment.centerLeft,
      child: Text(text, style: context.sizes.ui(context.colors.textTertiary)),
    ),
  );

  /// 对话分组在一处的几个成员。[place] 区分同一个分组在各处的收起状态，[placed] 为 true 时成员在不同项目里，
  /// 第二行写明项目和电脑，行尾放不下。
  List<Widget> _chatGroup(Strings strings, ChatGroup chat, String place, double x, {bool placed = false}) => _group(
    key: '$place/chats:${chat.id}',
    name: chat.name,
    count: chat.tasks.length,
    tasks: chat.tasks,
    x: x,
    onLongPress: chat.tasks.any((task) => task.computer.organizable)
        ? () => _menus.chatGroup(widget.computers, chat)
        : null,
    rows: () => [
      for (final task in chat.tasks)
        ..._task(
          strings,
          task,
          x + _half,
          subtitle: placed ? '${folderName(strings, task)} · ${task.computer.host.name}' : null,
        ),
    ],
  );

  /// 只先列前几条，其余收在“再显示”里，[keep] 选出始终显示的。能收起的不足 2 条时全部显示。
  List<Widget> _limited(
    Strings strings,
    List<Task> tasks,
    String key,
    double x,
    List<Widget> Function(Task task) row, {
    bool Function(Task task)? keep,
  }) {
    final more = 'more:$key';
    final kept = [
      for (final (index, task) in tasks.indexed)
        if (index < _visible || (keep?.call(task) ?? false)) task,
    ];
    final hidden = tasks.length - kept.length;
    return [
      for (final task in tasks)
        if (hidden < 2 || kept.contains(task))
          ...row(task)
        else
          ..._fold(more, _expanded.contains(more), () => row(task), part: task.session.id),
      if (hidden >= 2) _more(strings, more, hidden, x + _step),
    ];
  }

  Widget _more(Strings strings, String key, int hidden, double x) => _hint(
    _expanded.contains(key) ? strings.showLess : strings.showMore(hidden),
    x,
    onTap: () {
      // 各行分开动，太多时直接切换。
      if (hidden <= _movingRows) _move(key);
      setState(() => _expanded.remove(key) || _expanded.add(key));
    },
  );

  List<Widget> _group({
    required String key,
    required String name,
    required int count,
    required List<Task> tasks,
    required double x,
    required VoidCallback? onLongPress,
    required List<Widget> Function() rows,
    bool dim = false,
  }) {
    final colors = context.colors;
    final open = !_view.folded(key);
    final urgent = Tasks.mostUrgent(tasks);
    return [
      ListRow(
        key: ValueKey('row:$key'),
        x: x,
        icon: FoldCaret(open, size: 18, color: colors.textTertiary),
        title: name,
        style: context.sizes.ui(colors.textTertiary, weight: FontWeight.w500),
        after: Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Text('$count', style: context.sizes.meta(colors.textTertiary)),
        ),
        open: open,
        arrow: false,
        dim: dim,
        trailing: [if (!open && urgent != TaskStatus.idle) StatusMark(urgent)],
        onTap: () => _toggleFolded(key),
        onLongPress: onLongPress,
      ),
      ..._fold(key, open, rows),
    ];
  }

  /// 一个对话或 Domo，以及展开的子对话。[nested] 是挂在别的对话下面的，话题不画连线。
  ///
  /// Domo、状态视图里的对话和 [tall] 是两行带头像的，其余是单行，行尾有状态就显示状态，没有才显示时间。[note] 和
  /// [subtitle] 只用于单行。[time] 代替最近活动的时间。
  List<Widget> _task(
    Strings strings,
    Task task,
    double x, {
    String? note,
    String? subtitle,
    String? time,
    bool tall = false,
    bool pinned = false,
    bool nested = false,
    List<RowWire> wires = const [],
  }) {
    final colors = context.colors;
    final sizes = context.sizes;
    final Task(:computer, :session, visibleChildren: children) = task;
    final open = _expanded.contains(session.id);
    final status = switch (task.needBelow) {
      final below? when !open && below.index < task.status.index => below,
      _ => task.status,
    };
    final unread = status == TaskStatus.unread;
    final title = titleOf(strings, task);
    final toggle = children.isEmpty ? null : () => _toggle(session.id);
    final dim = !_view.activity && computer.showOffline;
    void enter() => SessionPage.open(context, computer, session);
    final menu = task.isAgent || TaskMenus.editable(task)
        ? () => _menus.task(task, nested: nested)
        : TaskMenus.canMarkRead(task)
        ? () => _menus.readMenu(task)
        : null;
    final mark = status == TaskStatus.idle ? null : StatusMark(status);
    final pin = pinned ? RowMark(LineIcons.pushPin, label: strings.pinned, filled: true) : null;
    final selected = AppShell.viewing(context, computer, session.id);
    final twoLines = task.isAgent || tall || _view.activity && !nested;
    final Widget row;
    if (task.isAgent) {
      final text = computer.activityOf(session.id)?.text;
      final topics = children.where((child) => child.isTopic).length;
      row = TallRow(
        x: x,
        avatar: TaskFace.of(
          task,
          size: sizes.avatar,
          mood: switch (status) {
            TaskStatus.waiting => AvatarMood.needs,
            // 看过的出错不再提醒，收起时话题里没看过的也算。
            TaskStatus.failed when task.failureUnseen || !open && task.needBelow != null => AvatarMood.error,
            TaskStatus.running || TaskStatus.background => AvatarMood.working,
            _ => AvatarMood.idle,
          },
        ),
        name: title,
        // 要决定什么、出错原因、正在做什么或最近的回复，由电脑取好。没有时写电脑名。
        beside: text == null ? null : computer.host.name,
        below: Text(text ?? computer.host.name),
        time: time ?? clock(task.latest, _tasks.now),
        end: [?mark],
        topics: topics > 0 ? strings.topicCount(topics) : null,
        open: open,
        toggle: topics > 0 ? toggle : null,
        toggleLabel: strings.childTasks(title),
        dim: dim,
        selected: selected,
        onTap: enter,
        onLongPress: menu,
      );
    } else if (twoLines) {
      row = TallRow(
        x: x,
        medium: true,
        emphasized: unread || task.needsUser,
        avatar: TaskFace.of(task, size: sizes.avatarMedium),
        name: title,
        below: task.due
            ? Text('${strings.snoozeDue} · ${folderName(strings, task)}')
            : WhereLine(project: folderName(strings, task), branch: task.branch, computer: computer),
        time: time ?? clock(task.latest, _tasks.now),
        end: [if (children.isNotEmpty && !open) RowNote('+${children.length}', whole: true), ?pin, ?mark],
        open: open,
        toggle: toggle,
        toggleLabel: strings.childTasks(title),
        dim: dim,
        selected: selected,
        onTap: enter,
        onLongPress: menu,
      );
    } else {
      row = ListRow(
        x: x,
        icon: HarnessMark(task.harness, size: sizes.glyph, dim: status == TaskStatus.idle),
        title: title,
        style: sizes.ui(unread ? colors.textPrimary : colors.textBody, weight: unread ? FontWeight.w600 : null),
        subtitle: subtitle,
        open: children.isEmpty ? null : open,
        toggle: toggle,
        toggleLabel: strings.childTasks(title),
        wires: wires,
        dim: dim,
        selected: selected,
        trailing: [
          if (note != null) RowNote(note),
          if (children.isNotEmpty && !open) RowNote('+${children.length}', whole: true),
          if (session.delegatedFrom != null && !nested)
            RowMark(
              task.behind != null ? LineIcons.robot : LineIcons.arrowElbowDownRight,
              label: dispatchedBy(strings, task),
            ),
          ?pin,
          if (mark != null)
            mark
          else if (!pinned && (time != null || task.latest > 0))
            RowNote(time ?? shortAgo(task.latest, _tasks.now), whole: true),
        ],
        onTap: enter,
        onLongPress: menu,
      );
    }
    // Domo 的子对话是话题，先只列几个，在进行和等处理的始终显示。
    final more = 'more:${session.id}';
    final all = _expanded.contains(more);
    final shown = [
      for (final (index, child) in children.indexed)
        if (!task.isAgent || index < _visibleTopics || Tasks.mostUrgent([child]).index < TaskStatus.unread.index) child,
    ];
    // 下一层的图标对齐这一层的文字，连线从这一层图标的中心出发。
    final inner = x + (twoLines ? sizes.avatar + tallGap : _step);
    final center = x + (twoLines ? sizes.avatar : sizes.icon) / 2;
    return [
      if (!TaskMenus.editable(task))
        KeyedSubtree(key: ValueKey(session.id), child: row)
      else
        SwipeActions(
          key: ValueKey(session.id),
          id: session.id,
          opened: _swiped,
          actions: [
            if (TaskMenus.snoozable(task, nested: nested))
              (icon: LineIcons.alarm, label: strings.snooze, primary: true, onTap: () => _menus.snooze(task)),
            (icon: LineIcons.archive, label: strings.archive, primary: false, onTap: () => _menus.archive([task])),
          ],
          child: row,
        ),
      ..._fold(session.id, open, () {
        List<Widget> nested(Task child) => _task(
          strings,
          child,
          inner,
          nested: true,
          wires: child.isTopic ? const [] : [...wires, (x: center, continues: child != (all ? children : shown).last)],
        );
        return [
          for (final child in children)
            if (shown.contains(child))
              ...nested(child)
            else
              ..._fold(more, all, () => nested(child), part: child.session.id),
          if (shown.length < children.length) _more(strings, more, children.length - shown.length, inner + _step),
        ];
      }),
    ];
  }
}
