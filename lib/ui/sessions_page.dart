import 'package:tenon_protocol/tenon_protocol.dart' show RelayTier;
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../connection/daemon_client.dart';
import '../connection/dial.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/tasks.dart';
import '../state/view_settings.dart';
import 'avatar_set.dart';
import 'connection_notice.dart';
import 'glass.dart';
import 'harness_mark.dart';
import 'new_task_page.dart';
import 'place_icon.dart';
import 'project_face.dart';
import 'round_button.dart';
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

/// 所有已配对电脑上的对话，有按项目和按状态两种视图。Domo 派出的在 `domo_tasks_page.dart`。
class SessionsPage extends StatefulWidget {
  const SessionsPage(this.computers, this.tasks, {required this.needs, required this.onNeeds, super.key});

  final Computers computers;
  final Tasks tasks;

  /// 等用户处理的件数，不含标在自己那一行的 Domo。点那一行时调用 [onNeeds]。
  final int needs;
  final VoidCallback onNeeds;

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  /// 列表先显示这么多条，其余点“再显示”。
  static const _visible = 5;

  /// Domo 的话题先显示这么多个。
  static const _visibleTopics = 3;

  /// 展开了子对话的对话，和点过“再显示”的列表。
  final _expanded = <String>{};
  _Foot? _foot;

  /// 滑开的那一行。
  final _swiped = ValueNotifier<String?>(null);

  Tasks get _tasks => widget.tasks;
  ViewSettings get _view => widget.computers.view;
  TaskMenus get _menus => TaskMenus(context, _tasks);

  /// 状态视图是灰底上的卡片，按项目是整片底色。
  bool get _cards => _view.activity;
  Color get _behind => _cards ? context.colors.raised : context.colors.sidebar;

  /// 第一层图标和头像的左缘，在卡片里从卡片算起。
  double get _start => _cards ? 14 : 16;

  /// 每一层的缩进。没有图标的标题只让里面的内容缩进半层。
  double get _step => context.sizes.indent;
  double get _half => _step / 2;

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
    // 底栏悬浮在列表上面，这里含它的高度。
    final bottom = MediaQuery.paddingOf(context).bottom;
    void push(Widget page) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    void show({required bool activity}) {
      if (_foot == _Foot.earlier) _foot = null;
      _view.activity = activity;
    }

    return Scaffold(
      backgroundColor: _cards ? colors.app : colors.sidebar,
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: RoundButton(
                      PhosphorIcons.magnifyingGlass,
                      label: strings.search,
                      raised: _cards,
                      onPressed: () => push(SessionListPage(widget.computers)),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 3, 16, 5),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      PageTitle(strings.tasks),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: [
                          _chip(strings.byFolder, on: !_cards, () => show(activity: false)),
                          _chip(strings.byActivity, on: _cards, () => show(activity: true)),
                        ],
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
                      bottom: (24, 84),
                      child: ListView(
                        // 最后一行要能滚到悬浮按钮上面。
                        padding: EdgeInsets.only(bottom: bottom + 98),
                        children: [
                          for (final computer in computers)
                            if (!computer.healthy)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                                child: ConnectionNotice(computer, list: true),
                              ),
                          if (_tasks.all.isEmpty)
                            EmptyHint(
                              strings.noTasks,
                              strings.noTasksHint,
                              loading: computers.any((computer) => computer.loading),
                            )
                          else
                            ..._cards ? _byActivity(strings) : _byFolder(strings),
                          ..._footer(strings),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Positioned(
              right: 18,
              bottom: bottom + 14,
              child: DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: colors.shadow2),
                child: IconButton(
                  onPressed: () => push(NewTaskPage(widget.computers)),
                  tooltip: strings.newTask,
                  icon: const Icon(PhosphorIcons.notePencilFill, size: 24),
                  style: IconButton.styleFrom(
                    fixedSize: const Size.square(56),
                    foregroundColor: Colors.white,
                    backgroundColor: colors.vivid,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 切换视图的胶囊，看上去高 34，点击范围 44。
  Widget _chip(String label, VoidCallback onTap, {required bool on}) {
    final colors = context.colors;
    return Flexible(
      child: Semantics(
        button: true,
        selected: on,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Container(
              constraints: const BoxConstraints(minHeight: 34),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                borderRadius: TenonRadius.full,
                color: on
                    ? colors.selected
                    : _cards
                    ? colors.raised
                    : colors.field,
              ),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.sizes.ui(
                    on ? colors.link : colors.textSecondary,
                    weight: on ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 一张卡片，没有内容时不显示。
  List<Widget> _card(List<Widget> rows, {String? title}) => [
    if (rows.isNotEmpty) Section(title: title, children: rows),
  ];

  Widget get _line => Divider(height: 13, thickness: 1, color: context.colors.borderSubtle);

  /// Domo、需要你和全局置顶，然后是跨电脑的项目分组和各台电脑。
  List<Widget> _byFolder(Strings strings) => [
    if (_tasks.agents.isNotEmpty) ...[for (final agent in _tasks.agents) ..._task(strings, agent, _start), _line],
    ..._needs(strings),
    for (final task in _tasks.pinned) ..._task(strings, task, _start, note: folderName(strings, task), pinned: true),
    if (_tasks.spread case final groups when groups.isNotEmpty) ...[
      const SizedBox(height: 12),
      for (final group in groups) ..._projectGroup(strings, group),
    ],
    for (final computer in _tasks.computers) ..._computer(strings, computer),
  ];

  List<Widget> _byActivity(Strings strings) {
    final places = _tasks.byActivity(_view.range);
    final running = places[TaskPlace.running] ?? const <Task>[];
    List<Widget> rows(Iterable<Task> tasks, {bool pinned = false}) => [
      for (final task in tasks) ..._task(strings, task, _start, pinned: pinned),
    ];
    return [
      ..._card(rows(_tasks.agents)),
      ..._card(_needs(strings)),
      ..._card(title: strings.pinned, rows(_tasks.pinned.where((task) => !task.needsUser), pinned: true)),
      ..._card(title: strings.toReview, rows(places[TaskPlace.review] ?? const [])),
      ..._card(
        title: strings.runningCount(running.length),
        _limited(strings, running, 'running', _start + context.sizes.avatar + tallGap, (task) => rows([task])),
      ),
      ..._card(title: strings.recentRangeOption(_view.range.name), rows(places[TaskPlace.recent] ?? const [])),
    ];
  }

  /// “稍后提醒”和“更早”在原处展开，“已归档”进单独一页。
  List<Widget> _footer(Strings strings) {
    final colors = context.colors;
    final earlier = _cards ? _tasks.byActivity(_view.range)[TaskPlace.earlier] ?? const <Task>[] : const <Task>[];
    final style = context.sizes.ui(colors.textSecondary);
    Widget icon(IconData icon) => Icon(icon, size: context.sizes.icon, color: colors.textTertiary);
    List<Widget> item(_Foot item, IconData mark, String title, List<Task> tasks, List<Widget> Function(Task) row) => [
      if (tasks.isNotEmpty) ...[
        ListRow(
          x: _start,
          icon: icon(mark),
          title: title,
          style: style,
          open: _foot == item,
          trailing: [RowNote('${tasks.length}')],
          onTap: () => setState(() => _foot = _foot == item ? null : item),
        ),
        if (_foot == item)
          for (final task in tasks) ...row(task),
      ],
    ];
    final rows = [
      ...item(_Foot.snoozed, PhosphorIcons.alarm, strings.snooze, _tasks.snoozed, (task) {
        final at = DateTime.fromMillisecondsSinceEpoch(task.session.snoozedUntil!);
        return _task(strings, task, _start, tall: true, time: snoozeText(strings, at, _tasks.now));
      }),
      ...item(_Foot.earlier, PhosphorIcons.clock, strings.earlier, earlier, (task) => _task(strings, task, _start)),
      // 旧版电脑不能归档。
      if (_tasks.computers.any((computer) => computer.client.supports((features) => features.sessionManagement)))
        ListRow(
          x: _start,
          icon: icon(PhosphorIcons.archive),
          title: strings.archivedTasks,
          style: style,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => SessionListPage(widget.computers, archived: true)),
          ),
        ),
    ];
    return _cards
        ? _card(rows)
        : [
            if (rows.isNotEmpty) ...[const SizedBox(height: 12), _line, ...rows],
          ];
  }

  List<Widget> _needs(Strings strings) => [
    if (widget.needs > 0)
      ListRow(
        x: _start,
        icon: Icon(PhosphorIcons.warningCircle, size: context.sizes.icon, color: context.colors.waiting),
        title: strings.needsCount(widget.needs),
        style: context.sizes.ui(context.colors.waiting, weight: FontWeight.w600),
        trailing: [const RowMark(PhosphorIcons.caretRight)],
        onTap: widget.onNeeds,
      ),
  ];

  List<Widget> _computer(Strings strings, Computer computer) {
    final colors = context.colors;
    final key = 'computer:${computer.host.id}';
    final open = !_view.folded(key);
    final online = computer.status == ConnectionStatus.open;
    // 只有一台电脑时不提它的名字。
    final alone = _tasks.computers.length == 1;
    final (:pins, :groups, :folders) = _tasks.on(computer);
    final urgent = Tasks.mostUrgent([
      ...pins,
      for (final group in groups) ...group.all,
      for (final folder in folders) ...folder.all,
    ]);
    return [
      const SizedBox(height: 12),
      ListRow(
        x: _start,
        icon: alone
            ? Icon(
                open ? PhosphorIcons.caretDown : PhosphorIcons.caretRight,
                size: context.sizes.icon,
                color: colors.textPrimary,
              )
            : PlaceIcon(
                computer.icon,
                fallback: PhosphorIcons.monitor,
                size: context.sizes.icon,
                color: colors.textPrimary,
              ),
        title: alone ? strings.projects : computer.host.name,
        arrow: !alone,
        style: context.sizes.title(colors.textPrimary),
        open: open,
        dim: !online,
        trailing: [
          RowNote(
            !online
                ? strings.statusOffline
                : switch (computer.client.transport) {
                    Transport.direct when computer.viaTailscale => strings.awayViaTs,
                    Transport.assist => strings.awayViaAssist,
                    Transport.webrtc => strings.linkWebRtc,
                    Transport.relay when computer.client.ordinary => strings.linkOrdinary,
                    Transport.relay when computer.client.relayTier == RelayTier.full => strings.linkFull,
                    Transport.relay => strings.linkRelay,
                    _ => strings.linkDirect,
                  },
          ),
          if (!open && urgent != TaskStatus.idle) StatusMark(urgent),
        ],
        onTap: () => _view.toggle(key),
      ),
      if (open) ...[
        for (final task in pins) ..._task(strings, task, _start, note: folderName(strings, task), pinned: true),
        for (final group in groups) ..._projectGroup(strings, group),
        if (pins.isNotEmpty || groups.isNotEmpty) const SizedBox(height: 8),
        ..._folders(strings, folders, _start),
      ],
    ];
  }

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
      dim: computers.every((computer) => computer.status != ConnectionStatus.open),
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
      if (folder != folders.last && !_view.folded(folder.key)) const SizedBox(height: 10),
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
        x: x,
        icon: ProjectIcon(
          project,
          image: computer.imageOf(project),
          folder: open ? PhosphorIcons.folderOpen : PhosphorIcons.folder,
        ),
        title: project?.name ?? strings.noProject,
        style: context.sizes.ui(context.colors.textPrimary),
        open: open,
        dim: computer.status != ConnectionStatus.open,
        trailing: [if (spread) RowNote(computer.host.name), if (!open && urgent != TaskStatus.idle) StatusMark(urgent)],
        onTap: () => _view.toggle(key),
        onLongPress: _menus.folder(folder),
      ),
      if (open) ...[
        for (final task in pins) ..._task(strings, task, inner, pinned: true),
        for (final chat in chats) ..._chatGroup(strings, chat, key, inner),
        // 在进行和等处理的不收起。
        ..._limited(strings, tasks, key, inner, (task) => _task(strings, task, inner), keep: (task) => task.busy),
        if (folder.all.isEmpty && !folder.moved) _hint(strings.noTasks, inner + _step),
      ],
    ];
  }

  Widget _hint(String text, double x, {VoidCallback? onTap}) => InkWell(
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
      for (final task in hidden < 2 || _expanded.contains(more) ? tasks : kept) ...row(task),
      if (hidden >= 2) _more(strings, more, hidden, x + _step),
    ];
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
        icon: Icon(open ? PhosphorIcons.caretDown : PhosphorIcons.caretRight, size: 16, color: colors.textTertiary),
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
        onTap: () => _view.toggle(key),
        onLongPress: onLongPress,
      ),
      if (open) ...rows(),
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
    final Task(:computer, :session, :children) = task;
    final open = _expanded.contains(session.id);
    final status = switch (task.needBelow) {
      final below? when !open && below.index < task.status.index => below,
      _ => task.status,
    };
    final unread = status == TaskStatus.unread;
    final title = titleOf(strings, task);
    final toggle = children.isEmpty ? null : () => _toggle(session.id);
    final dim = computer.status != ConnectionStatus.open;
    void enter() => Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => SessionPage(computer, session, title: task.isSubagent ? title : null)),
    );
    final menu = TaskMenus.editable(task) ? () => _menus.task(task, nested: nested) : null;
    final mark = status == TaskStatus.idle ? null : StatusMark(status);
    final pin = pinned ? RowMark(PhosphorIcons.pushPinFill, label: strings.pinned) : null;
    final twoLines = task.isAgent || tall || _cards && !nested;
    final Widget row;
    if (task.isAgent) {
      final text = computer.activityOf(session.id)?.text;
      final topics = children.where((child) => child.isTopic).length;
      row = TallRow(
        x: x,
        avatar: TaskFace.of(
          task,
          size: sizes.avatar,
          behind: _behind,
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
        end: [?mark, if (topics > 0) RowNote(strings.topicCount(topics))],
        open: open,
        toggle: toggle,
        toggleLabel: strings.childTasks(title),
        dim: dim,
        onTap: enter,
        onLongPress: menu,
      );
    } else if (twoLines) {
      row = TallRow(
        x: x,
        medium: true,
        avatar: TaskFace.of(task, size: sizes.avatarMedium, behind: _behind),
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
        onTap: enter,
        onLongPress: menu,
      );
    } else {
      row = ListRow(
        x: x,
        icon: HarnessMark(task.harness, dim: status == TaskStatus.idle),
        title: title,
        style: sizes.ui(unread ? colors.textPrimary : colors.textBody, weight: unread ? FontWeight.w600 : null),
        subtitle: subtitle,
        open: children.isEmpty ? null : open,
        toggle: toggle,
        toggleLabel: strings.childTasks(title),
        wires: wires,
        dim: dim,
        trailing: [
          if (note != null) RowNote(note),
          if (children.isNotEmpty && !open) RowNote('+${children.length}', whole: true),
          if (session.delegatedFrom != null && !nested)
            RowMark(
              task.behind != null ? PhosphorIcons.robot : PhosphorIcons.arrowElbowDownRight,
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
    final all = _expanded.contains('more:${session.id}');
    final shown = [
      for (final (index, child) in children.indexed)
        if (!task.isAgent || all || index < _visibleTopics || Tasks.mostUrgent([child]).index < TaskStatus.unread.index)
          child,
    ];
    // 下一层的图标对齐这一层的文字，连线从这一层图标的中心出发。
    final inner = x + (twoLines ? sizes.avatar + tallGap : _step);
    final center = x + (twoLines ? sizes.avatar : sizes.icon) / 2;
    return [
      if (!TaskMenus.editable(task))
        row
      else
        SwipeActions(
          key: ValueKey(session.id),
          id: session.id,
          opened: _swiped,
          color: _behind,
          actions: [
            if (TaskMenus.snoozable(task, nested: nested))
              (icon: PhosphorIcons.alarmFill, label: strings.snooze, primary: true, onTap: () => _menus.snooze(task)),
            (
              icon: PhosphorIcons.archiveFill,
              label: strings.archive,
              primary: false,
              onTap: () => _menus.archive([task]),
            ),
          ],
          child: row,
        ),
      if (open) ...[
        for (final child in shown)
          ..._task(
            strings,
            child,
            inner,
            nested: true,
            wires: child.isTopic ? const [] : [...wires, (x: center, continues: child != shown.last)],
          ),
        if (task.isAgent && (all || shown.length < children.length))
          _more(strings, 'more:${session.id}', children.length - shown.length, inner + _step),
      ],
    ];
  }
}
