import 'package:material_ui/material_ui.dart';

import '../connection/daemon_client.dart';
import '../connection/dial.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/tasks.dart';
import '../state/view_settings.dart';
import 'connection_notice.dart';
import 'harness_mark.dart';
import 'new_task_page.dart';
import 'place_icon.dart';
import 'section.dart';
import 'session_list_page.dart';
import 'session_page.dart';
import 'snooze.dart';
import 'swipe_actions.dart';
import 'task_menus.dart';
import 'task_row.dart';
import 'theme.dart';

/// 末尾能原处展开的两项。
enum _Foot { snoozed, earlier }

/// 所有已配对电脑上的任务，有按文件夹和活动两种视图。
class SessionsPage extends StatefulWidget {
  const SessionsPage(this.computers, this.tasks, {required this.needs, required this.onNeeds, super.key});

  final Computers computers;
  final Tasks tasks;

  /// 等用户处理的件数，点那一行时调用 [onNeeds]。
  final int needs;
  final VoidCallback onNeeds;

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  /// 列表先显示这么多条，其余点“再显示”。
  static const _visible = 5;

  /// 总管的话题先显示这么多个。
  static const _visibleTopics = 3;

  /// 展开了子对话的对话，和点过“再显示”的列表。
  final _expanded = <String>{};
  _Foot? _foot;

  /// 滑开的那一行。
  final _swiped = ValueNotifier<String?>(null);

  Tasks get _tasks => widget.tasks;
  ViewSettings get _view => widget.computers.view;
  TaskMenus get _menus => TaskMenus(context, widget.computers, _tasks);
  bool get _many => _tasks.computers.length > 1;

  @override
  void dispose() {
    _swiped.dispose();
    super.dispose();
  }

  void _toggle(String key) => setState(() => _expanded.remove(key) || _expanded.add(key));

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final computers = _tasks.computers;
    final activity = _view.activity;
    Widget button(IconData icon, String label, VoidCallback onPressed, {bool? on}) => Semantics(
      toggled: on,
      child: IconButton(
        onPressed: onPressed,
        tooltip: label,
        icon: Icon(icon, size: 22),
        style: IconButton.styleFrom(
          fixedSize: const Size.square(40),
          foregroundColor: on ?? false ? colors.accent : colors.textSecondary,
          backgroundColor: on ?? false ? colors.accent.withValues(alpha: 0.18) : null,
          shape: const RoundedRectangleBorder(borderRadius: TenonRadius.xl),
        ),
      ),
    );
    void push(Widget page) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(rowStart, 4, 8, 4),
              child: Row(
                children: [
                  Expanded(child: PageTitle(strings.tasks)),
                  button(Icons.search, strings.search, () => push(SessionListPage(widget.computers))),
                  button(Icons.filter_list, strings.activityView, () {
                    if (_foot == _Foot.earlier) _foot = null;
                    _view.activity = !activity;
                  }, on: activity),
                  button(Icons.add, strings.newTask, () => push(NewTaskPage(widget.computers))),
                ],
              ),
            ),
            Expanded(
              child: NotificationListener<ScrollStartNotification>(
                onNotification: (_) {
                  _swiped.value = null;
                  return false;
                },
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 20),
                  children: [
                    for (final computer in computers)
                      if (!computer.healthy)
                        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: ConnectionNotice(computer)),
                    if (_tasks.all.isEmpty)
                      EmptyHint(
                        strings.noTasks,
                        strings.noTasksHint,
                        loading: computers.any((computer) => computer.loading),
                      )
                    else
                      ...activity ? _byActivity(strings) : _byFolder(strings),
                    ..._footer(strings),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 总管、需要你、全局置顶，然后是各台电脑。
  List<Widget> _byFolder(Strings strings) => [
    for (final agent in _tasks.agents) ..._agent(strings, agent, rowStart),
    ..._needs(strings),
    for (final task in _tasks.pinned) ..._task(strings, task, rowStart, note: folderName(strings, task), pinned: true),
    for (final computer in _tasks.computers) ..._computer(strings, computer),
  ];

  List<Widget> _byActivity(Strings strings) {
    const x = rowStart + rowHalf;
    final places = _tasks.byActivity(_view.range);
    final running = places[TaskPlace.running] ?? const [];
    return [
      ..._section(strings.superAgents, [for (final agent in _tasks.agents) ..._agent(strings, agent, x)]),
      if (widget.needs > 0) const SizedBox(height: 16),
      ..._needs(strings),
      ..._section(strings.pinned, [
        for (final task in _tasks.pinned)
          if (!task.needsUser) ..._task(strings, task, x, note: folderName(strings, task)),
      ]),
      ..._section(
        strings.toReview,
        _blocks(strings, places[TaskPlace.review], x, (task, x, group) {
          final due = task.due;
          if (!due && task.status != TaskStatus.unread) return _brief(strings, task, x, group);
          return _task(
            strings,
            task,
            x,
            note: group,
            time: false,
            subtitle: due ? '${strings.snoozeDue} · ${folderName(strings, task)}' : _where(strings, task),
          );
        }),
      ),
      ..._section(
        strings.runningCount(running.where((task) => task.busy).length),
        _blocks(
          strings,
          running,
          x,
          (task, x, group) => _brief(strings, task, x, group),
          more: 'running',
          keepBusy: false,
        ),
      ),
      ..._section(
        strings.recentRangeOption(_view.range.name),
        _blocks(strings, places[TaskPlace.recent], x, (task, x, group) => _brief(strings, task, x, group)),
      ),
    ];
  }

  /// 活动视图的一个分区，没有内容时不显示。
  List<Widget> _section(String title, List<Widget> rows) => [
    if (rows.isNotEmpty) ...[
      Padding(
        padding: const EdgeInsets.fromLTRB(rowStart, 20, 16, 6),
        child: Text(
          title,
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: context.colors.textTertiary),
        ),
      ),
      ...rows,
    ],
  ];

  /// “稍后提醒”和“更早”在原处展开，“已归档”进单独一页。
  List<Widget> _footer(Strings strings) {
    final colors = context.colors;
    const x = rowStart + rowHalf;
    final earlier = _view.activity
        ? _tasks.byActivity(_view.range)[TaskPlace.earlier] ?? const <Task>[]
        : const <Task>[];
    final style = TextStyle(fontSize: 15.5, color: colors.textSecondary);
    Widget icon(IconData icon) => Icon(icon, size: 18, color: colors.textSecondary);
    List<Widget> item(_Foot item, IconData mark, String title, List<Task> tasks, List<Widget> Function() rows) => [
      if (tasks.isNotEmpty)
        ListRow(
          x: rowStart,
          icon: icon(mark),
          title: title,
          style: style,
          open: _foot == item,
          trailing: [RowNote('${tasks.length}')],
          onTap: () => setState(() => _foot = _foot == item ? null : item),
        ),
      if (_foot == item) ...rows(),
    ];
    return [
      Divider(height: 35, thickness: 1, indent: rowStart, endIndent: 16, color: colors.borderSubtle),
      ...item(_Foot.snoozed, Icons.alarm, strings.snooze, _tasks.snoozed, () {
        return [
          for (final task in _tasks.snoozed)
            ..._task(
              strings,
              task,
              x,
              note: snoozeText(strings, DateTime.fromMillisecondsSinceEpoch(task.session.snoozedUntil!), _tasks.now),
              time: false,
            ),
        ];
      }),
      ...item(_Foot.earlier, Icons.schedule, strings.earlier, earlier, () {
        return _blocks(
          strings,
          earlier,
          x,
          (task, x, group) => _task(strings, task, x, note: group ?? folderName(strings, task)),
        );
      }),
      ListRow(
        x: rowStart,
        icon: icon(Icons.archive_outlined),
        title: strings.archivedTasks,
        style: style,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => SessionListPage(widget.computers, archived: true)),
        ),
      ),
    ];
  }

  List<Widget> _needs(Strings strings) => [
    if (widget.needs > 0)
      ListRow(
        x: rowStart,
        icon: Icon(Icons.error_outline, size: 18, color: context.colors.waiting),
        title: strings.needsCount(widget.needs),
        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: context.colors.waiting),
        after: Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Icon(Icons.chevron_right, size: 16, color: context.colors.textTertiary),
        ),
        onTap: widget.onNeeds,
      ),
  ];

  List<Widget> _computer(Strings strings, Computer computer) {
    final colors = context.colors;
    final key = 'computer:${computer.host.id}';
    final open = !_view.folded(key);
    final online = computer.status == ConnectionStatus.open;
    final (:pins, :groups, :folders) = _tasks.on(computer);
    final urgent = Tasks.mostUrgent([
      ...pins,
      for (final folder in [...groups.values.expand((folders) => folders), ...folders]) ...[
        ...folder.pins,
        ...folder.tasks,
      ],
    ]);
    return [
      const SizedBox(height: 24),
      ListRow(
        x: rowStart,
        icon: PlaceIcon(computer.icon, fallback: Icons.laptop_mac, size: 20, color: colors.textPrimary),
        title: computer.host.name,
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: colors.textPrimary),
        open: open,
        dim: !online,
        trailing: [
          RowNote(
            !online
                ? strings.statusOffline
                : switch (computer.client.transport) {
                    Transport.webrtc => strings.linkWebRtc,
                    Transport.relay => strings.linkRelay,
                    _ => strings.linkDirect,
                  },
          ),
          if (!open && urgent != TaskStatus.idle) StatusMark(urgent),
        ],
        onTap: () => _view.toggle(key),
      ),
      if (open) ...[
        for (final task in pins) ..._task(strings, task, rowStart, note: folderName(strings, task), pinned: true),
        for (final folders in groups.values) ..._projectGroup(strings, computer, folders),
        if (pins.isNotEmpty || groups.isNotEmpty) const SizedBox(height: 8),
        ..._folders(strings, folders, rowStart),
      ],
    ];
  }

  List<Widget> _projectGroup(Strings strings, Computer computer, List<Folder> folders) {
    final group = folders.first.group!;
    return _group(
      key: '${computer.host.id}/group:${group.id}',
      name: group.name,
      count: folders.length,
      tasks: [
        for (final folder in folders) ...[...folder.pins, ...folder.tasks],
      ],
      x: rowStart,
      dim: computer.status != ConnectionStatus.open,
      onLongPress: computer.organizable ? () => _menus.projectGroup(computer, group) : null,
      rows: () => _folders(strings, folders, rowStart + rowHalf),
    );
  }

  /// 展开的项目后面留空。
  List<Widget> _folders(Strings strings, List<Folder> folders, double x) => [
    for (final folder in folders) ...[
      ..._folder(strings, folder, x),
      if (folder != folders.last && !_view.folded(folder.key)) const SizedBox(height: 10),
    ],
  ];

  List<Widget> _folder(Strings strings, Folder folder, double x) {
    final Folder(:computer, :project, :pins, :tasks, :key) = folder;
    final open = !_view.folded(key);
    final urgent = Tasks.mostUrgent([...pins, ...tasks]);
    const inner = rowStep;
    return [
      ListRow(
        x: x,
        icon: PlaceIcon(project?.icon, fallback: open ? Icons.folder_open : Icons.folder_outlined, size: 18),
        title: project?.name ?? strings.noProject,
        style: TextStyle(fontSize: 15.5, color: context.colors.textPrimary),
        open: open,
        dim: computer.status != ConnectionStatus.open,
        trailing: [if (!open && urgent != TaskStatus.idle) StatusMark(urgent)],
        onTap: () => _view.toggle(key),
        onLongPress: _menus.folder(folder),
      ),
      if (open) ...[
        for (final task in pins) ..._task(strings, task, x + inner, pinned: true),
        ..._blocks(
          strings,
          tasks,
          x + inner,
          (task, x, group) => _task(strings, task, x, note: group),
          foldKey: key,
          more: key,
        ),
        if (pins.isEmpty && tasks.isEmpty && !folder.moved) _hint(strings.noTasks, x + inner + rowStep),
      ],
    ];
  }

  Widget _hint(String text, double x, {VoidCallback? onTap}) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: EdgeInsets.only(left: x, right: 16),
      alignment: Alignment.centerLeft,
      child: Text(text, style: TextStyle(fontSize: 14.5, color: context.colors.textTertiary)),
    ),
  );

  /// 对话分组在前，没分组的在后。[row] 画一个对话，分组在这里只有它一个成员时给出分组名。
  ///
  /// [foldKey] 区分同一个分组在各处的收起状态。[more] 不为 null 时，超出的收在“再显示”里，
  /// [keepBusy] 为 true 时在进行和等处理的不收。
  List<Widget> _blocks(
    Strings strings,
    List<Task>? tasks,
    double x,
    List<Widget> Function(Task task, double x, String? group) row, {
    String foldKey = 'activity',
    String? more,
    bool keepBusy = true,
  }) {
    if (tasks == null) return const [];
    final blocks = Tasks.blocks(tasks);
    final expanded = _expanded.contains('more:$more');
    final kept = more == null || expanded ? blocks : _limit(blocks, keepBusy: keepBusy);
    return [
      for (final (:groupId, :tasks) in kept)
        if (groupId == null)
          ...row(tasks.single, x, null)
        else if (tasks.length == 1)
          ...row(tasks.single, x, _tasks.groups[groupId]!.name)
        else
          ..._group(
            key: '$foldKey/chats:$groupId',
            name: _tasks.groups[groupId]!.name,
            count: tasks.length,
            tasks: tasks,
            x: x,
            onLongPress: tasks.any((task) => task.computer.organizable) ? () => _menus.chatGroup(groupId, tasks) : null,
            rows: () => [for (final task in tasks) ...row(task, x + rowHalf, null)],
          ),
      if (more != null && (expanded || kept.length < blocks.length))
        _more(strings, 'more:$more', blocks.length - kept.length, x + rowStep),
    ];
  }

  /// 没分组的只留前几条。能收起的不足 2 条时全部显示。
  static List<TaskBlock> _limit(List<TaskBlock> blocks, {required bool keepBusy}) {
    var singles = 0;
    final kept = [
      for (final block in blocks)
        if (block.groupId != null ||
            singles++ < _visible ||
            (keepBusy && Tasks.mostUrgent(block.tasks).index < TaskStatus.unread.index))
          block,
    ];
    return blocks.length - kept.length < 2 ? blocks : kept;
  }

  Widget _more(Strings strings, String key, int hidden, double x) =>
      _hint(_expanded.contains(key) ? strings.showLess : strings.showMore(hidden), x, onTap: () => _toggle(key));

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
        x: x,
        icon: Icon(open ? Icons.expand_more : Icons.chevron_right, size: 18, color: colors.textTertiary),
        title: name,
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: colors.textSecondary),
        after: Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Text('$count', style: TextStyle(fontSize: 14, color: colors.textTertiary)),
        ),
        open: open,
        arrow: false,
        dim: dim,
        trailing: [if (!open && urgent != TaskStatus.idle) StatusMark(urgent)],
        onTap: () => _view.toggle(key),
        onLongPress: onLongPress,
      ),
      if (open) ...rows(),
    ];
  }

  /// 总管一行，写明派出的件数和所在电脑。话题点箭头展开。
  List<Widget> _agent(Strings strings, Task agent, double x) => _task(
    strings,
    agent,
    x,
    note: [
      if (agent.dispatched.isNotEmpty) strings.dispatchedCount(agent.dispatched.length),
      if (_many) agent.computer.host.name,
    ].join(' · '),
    time: false,
  );

  /// 单行，行尾写项目或分组名。
  List<Widget> _brief(Strings strings, Task task, double x, String? group) =>
      _task(strings, task, x, note: group ?? folderName(strings, task), time: false);

  /// 项目、分支、电脑和时间。
  String _where(Strings strings, Task task) => [
    folderName(strings, task),
    ?task.branch,
    if (_many) task.computer.host.name,
    timeAgo(strings, task.latest),
  ].join(' · ');

  /// 一个对话和展开的子对话。行尾有状态就显示状态，没有才显示时间。[nested] 是挂在别的对话下面的，话题不画连线。
  List<Widget> _task(
    Strings strings,
    Task task,
    double x, {
    String? note,
    String? subtitle,
    bool time = true,
    bool pinned = false,
    bool nested = false,
    List<bool> wires = const [],
  }) {
    final colors = context.colors;
    final Task(:computer, :session, :children) = task;
    final open = _expanded.contains(session.id);
    final status = switch (task.needBelow) {
      final below? when !open && below.index < task.status.index => below,
      _ => task.status,
    };
    final unread = status == TaskStatus.unread;
    final title = titleOf(strings, task);
    final row = ListRow(
      x: x,
      icon: task.isAgent
          ? Icon(Icons.hub_outlined, size: 18, color: colors.textSecondary)
          : HarnessMark(task.harness, dim: status == TaskStatus.idle),
      title: title,
      style: TextStyle(
        fontSize: 15.5,
        fontWeight: unread ? FontWeight.w600 : null,
        color: unread ? colors.textPrimary : colors.textBody,
      ),
      subtitle: subtitle,
      open: children.isEmpty ? null : open,
      toggle: children.isEmpty ? null : () => _toggle(session.id),
      toggleLabel: strings.childTasks(title),
      wires: wires,
      dim: computer.status != ConnectionStatus.open,
      trailing: [
        if (note != null && note.isNotEmpty) RowNote(note),
        if (children.isNotEmpty && !open && !task.isAgent) RowNote('+${children.length}'),
        if (session.delegatedFrom != null && !nested && !_view.activity)
          RowMark(
            task.byAgent ? Icons.hub_outlined : Icons.subdirectory_arrow_right,
            label: dispatchedBy(strings, task),
          ),
        if (pinned) RowMark(Icons.push_pin_outlined, label: strings.pinned),
        if (status != TaskStatus.idle)
          StatusMark(status)
        else if (time && !pinned && task.latest > 0)
          RowNote(_shortAgo(task.latest)),
      ],
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => SessionPage(computer, session, title: task.isSubagent ? title : null)),
      ),
      onLongPress: TaskMenus.editable(task) ? () => _menus.task(task, nested: nested) : null,
    );
    // 总管的子对话是话题，先只列几个，在进行和等处理的始终显示。
    final all = _expanded.contains('more:${session.id}');
    final shown = [
      for (final (index, child) in children.indexed)
        if (!task.isAgent || all || index < _visibleTopics || Tasks.mostUrgent([child]).index < TaskStatus.unread.index)
          child,
    ];
    return [
      if (!TaskMenus.editable(task))
        row
      else
        SwipeActions(
          key: ValueKey(session.id),
          id: session.id,
          opened: _swiped,
          actions: [
            if (TaskMenus.snoozable(task, nested: nested))
              (icon: Icons.alarm, label: strings.snooze, primary: true, onTap: () => _menus.snooze(task)),
            (icon: Icons.archive_outlined, label: strings.archive, primary: false, onTap: () => _menus.archive([task])),
          ],
          child: row,
        ),
      if (open) ...[
        for (final child in shown)
          ..._task(
            strings,
            child,
            x + rowStep,
            nested: true,
            wires: child.isTopic ? const [] : [...wires, child != shown.last],
          ),
        if (task.isAgent && (all || shown.length < children.length))
          _more(strings, 'more:${session.id}', children.length - shown.length, x + rowStep * 2),
      ],
    ];
  }

  /// 行尾用的最短写法，例如“5m”“3h”“2d”，不到一分钟也算 1m。
  String _shortAgo(int at) {
    final elapsed = _tasks.now.difference(DateTime.fromMillisecondsSinceEpoch(at));
    if (elapsed.inHours < 1) return '${elapsed.inMinutes < 1 ? 1 : elapsed.inMinutes}m';
    return elapsed.inDays < 1 ? '${elapsed.inHours}h' : '${elapsed.inDays}d';
  }
}

String timeAgo(Strings strings, int at) {
  final elapsed = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at));
  if (elapsed.inMinutes < 1) return strings.justNow;
  if (elapsed.inHours < 1) return strings.minutesAgo(elapsed.inMinutes);
  if (elapsed.inDays < 1) return strings.hoursAgo(elapsed.inHours);
  return strings.daysAgo(elapsed.inDays);
}
