import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/message_search.dart';
import '../state/tasks.dart';
import 'app_shell.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'message_hits.dart';
import 'new_task_page.dart';
import 'project_face.dart';
import 'section.dart';
import 'session_page.dart';
import 'tall_row.dart';
import 'task_menus.dart';
import 'task_row.dart';
import 'theme.dart';

/// 按标题、项目、电脑和说过的话搜索对话，包括已归档的。[archived] 为 true 时只列出已归档的，可以恢复。
///
/// 平板横屏时盖在左栏的对话列表上，旋转时在左栏和单独一页之间搬动，输入的内容和滚动的位置不变。
class SessionListPage extends StatefulWidget {
  SessionListPage(this.computers, {this.archived = false}) : super(key: GlobalKey<_SessionListPageState>());

  void focusSearch() => (key! as GlobalKey<_SessionListPageState>).currentState?._focus.requestFocus();

  final Computers computers;
  final bool archived;

  @override
  State<SessionListPage> createState() => _SessionListPageState();
}

class _SessionListPageState extends State<SessionListPage> {
  final _focus = FocusNode();
  final _query = TextEditingController();
  late TextEditingValue _typed = _query.value;

  /// 左栏直接在背景上，单独一页有 [Scaffold]，换外框时里面的内容留着。
  final _body = GlobalKey();

  /// 各台电脑上的全部对话，包括已归档的，还没读到的没有。
  final _lists = <Computer, ListSessionsResult>{};

  /// 各台电脑上次读已归档时的任务列表。列表更新后（恢复、别处归档、重新连上）重读。
  final _basis = <Computer, List<Session>?>{};

  late final _messages = MessageSearch(widget.computers);

  /// 标题先列这么多条，点一次多列 [_step] 条，免得消息内容被挤到很下面。
  static const _few = 6;
  static const _step = 20;
  int _shown = _few;
  int _projectsShown = _few;

  /// 搜到消息之前已经列出的对话。之后才读到的补在最下面，不推开正在看的。
  Set<String> _early = const {};

  /// 最后点开的那条消息。
  MessageMatch? _opened;

  @override
  void initState() {
    super.initState();
    if (!widget.archived) _query.addListener(_onTyped);
    widget.computers.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.computers.removeListener(_load);
    _messages.dispose();
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  /// 分栏时清空搜索词就回到对话列表。删掉的只是没选定的拼音时不算。
  void _onTyped() {
    final before = _typed;
    _typed = _query.value;
    if (_typed.text != before.text) _shown = _projectsShown = _few;
    _messages.search(_typed.text);
    if (_typed.text.isNotEmpty || before.text.isEmpty || before.composing.isValid) return;
    if (AppShell.of(context).split) AppShell.of(context).closeList();
  }

  void _load() {
    for (final computer in widget.computers.shown) {
      if (!computer.manageable || computer.sessions == null || identical(_basis[computer], computer.sessions)) continue;
      _basis[computer] = computer.sessions;
      _read(computer);
    }
  }

  Future<void> _read(Computer computer) async {
    try {
      final result = await computer.client.request<ListSessionsResult>(const ListSessions(includeArchived: true));
      if (mounted) setState(() => _lists[computer] = result);
    } on Disconnected {
      // 重新连上后会再读。
    } on RequestFailed catch (error) {
      if (mounted) _tell(Strings.of(context).loadFailed(computer.host.name, '$error'));
    }
  }

  Future<void> _restore(Computer computer, Session session) async {
    final strings = Strings.of(context);
    // 归档前的结果不算新的，恢复后不进“待查看”。
    computer.markSeen(_lists[computer]!.activities?.where((activity) => activity.sessionId == session.id).firstOrNull);
    try {
      await computer.client.request<Session>(UpdateSession(sessionId: session.id, archived: false));
    } on Disconnected {
      _tell(strings.changeInterrupted);
    } on RequestFailed catch (error) {
      _tell(strings.changeFailed('$error'));
    }
  }

  Session? _sessionOf(MessageHit hit) => [
    ...?hit.computer.sessions,
    ...?_lists[hit.computer]?.sessions,
  ].where((session) => session.id == hit.match.sessionId).firstOrNull;

  Future<void> _openHit(MessageHit hit) async {
    // 已归档的列表还没读到。
    if (_sessionOf(hit) == null) await _read(hit.computer);
    final session = _sessionOf(hit);
    if (session == null || !mounted) return;
    setState(() => _opened = hit.match);
    SessionPage.open(context, hit.computer, session, found: hit.match);
  }

  void _tell(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final split = AppShell.splitOf(context);
    final body = KeyedSubtree(
      key: _body,
      child: PageArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([widget.computers, _query, _messages]),
          builder: (context, _) {
            final rows = widget.archived ? _archivedRows(strings) : _taskRows(strings);
            bool found(_Item row) => matchesAll(
              _query.text,
              '${row.title} ${row.project?.name ?? strings.noProject} ${row.computer.host.name}',
            );
            final shown = rows.where(found).toList()..sort((a, b) => b.at.compareTo(a.at));
            final loading = widget.archived
                ? widget.computers.shown.any((item) => item.manageable && _lists[item] == null)
                : _messages.busy;
            final children = widget.archived
                ? [for (final row in shown) _Row(row, tagged: false)]
                : _results(strings, shown, _archivedRows(strings).where(found).toList());
            return Column(
              children: [
                PageBar(
                  widget.archived ? strings.archivedTasks : strings.search,
                  onBack: AppShell.listOf(context) == widget ? AppShell.of(context).closeList : null,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: TextField(
                    controller: _query,
                    focusNode: _focus,
                    autofocus: !widget.archived,
                    style: context.sizes.input(context.sizes.ui(colors.textPrimary)),
                    decoration: InputDecoration(
                      hintText: widget.archived ? strings.searchArchivedHint : strings.searchTasksHint,
                      hintStyle: TextStyle(color: colors.textTertiary),
                      prefixIcon: LineIcon(
                        LineIcons.magnifyingGlass,
                        size: context.sizes.icon,
                        color: colors.textTertiary,
                      ),
                      suffixIcon: split && _query.text.isNotEmpty
                          ? IconButton(
                              onPressed: _query.clear,
                              tooltip: strings.clear,
                              icon: LineIcon(LineIcons.x, size: context.sizes.icon, color: colors.textTertiary),
                            )
                          : null,
                      isDense: true,
                      filled: true,
                      fillColor: split ? colors['wall.field'] : colors.field,
                      border: const OutlineInputBorder(borderRadius: TenonRadius.full, borderSide: BorderSide.none),
                    ),
                  ),
                ),
                if (widget.computers.picked case final picked? when !widget.archived && widget.computers.all.length > 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(strings.searchOnly(picked.host.name), style: context.sizes.meta(colors.textTertiary)),
                  ),
                Expanded(
                  child: ListView.builder(
                    padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 8),
                    itemCount: children.isEmpty ? 1 : children.length,
                    itemBuilder: (_, index) => children.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                            child: Center(
                              child: loading
                                  ? const CircularProgressIndicator()
                                  : Text(
                                      _nothing(strings, any: rows.isNotEmpty),
                                      textAlign: TextAlign.center,
                                      style: context.sizes.ui(colors.textTertiary),
                                    ),
                            ),
                          )
                        : children[index],
                  ),
                ),
                if (_query.text.trim().isNotEmpty && !widget.archived) SearchNotes(_messages),
              ],
            );
          },
        ),
      ),
    );
    return split ? body : Scaffold(backgroundColor: colors['wall.panel'], body: body);
  }

  String _nothing(Strings strings, {required bool any}) {
    if (widget.archived) return any ? strings.nothingFound : strings.nothingArchived;
    if (_query.text.trim().isEmpty) return strings.nothingFound;
    return _messages.searched ? strings.searchNothing : strings.searchNothingInTitles;
  }

  /// 和桌面一样，名称匹配排在只匹配路径的前面，同类保持电脑和项目的顺序。
  List<Widget> _projects(Strings strings) {
    final shown = widget.computers.shown;
    final names = <Widget>[];
    final paths = <Widget>[];
    for (final computer in shown) {
      if (!computer.usable) continue;
      for (final project in computer.newTask.projects) {
        if (!matchesAll(_query.text, '${project.name} ${project.path}')) continue;
        final rows = matchesAll(_query.text, project.name) ? names : paths;
        rows.add(
          TallRow(
            x: 16,
            avatar: ProjectFace(project, image: computer.imageOf(project), size: context.sizes.avatar),
            name: project.name,
            below: shown.length == 1 ? Text(project.path) : WhereLine(project: project.path, computer: computer),
            onTap: () =>
                AppShell.open(context, NewTaskPage(widget.computers, computer: computer, projectId: project.id)),
          ),
        );
      }
    }
    final hidden = names.length + paths.length - _projectsShown;
    return [
      if (names.isNotEmpty || paths.isNotEmpty) _Heading(strings.projects),
      ...names.followedBy(paths).take(_projectsShown),
      if (hidden > 0)
        _MoreRow(strings.showMore(min(hidden, _step)), onTap: () => setState(() => _projectsShown += _step)),
    ];
  }

  /// 标题和项目在前，接着是消息内容。没有输入时列出全部对话，不含已归档的。
  List<Widget> _results(Strings strings, List<_Item> tasks, List<_Item> archived) {
    if (_query.text.trim().isEmpty) return [for (final task in tasks) _Row(task)];
    final hits = _messages.hits;
    final found = [...tasks, ...archived..sort((a, b) => b.at.compareTo(a.at))];
    if (hits.isEmpty) _early = {for (final row in found) row.session.id};
    final early = found.where((row) => _early.contains(row.session.id)).toList();
    // 那台电脑的消息先接上，免得又插到它们前面。
    final late = found.where((row) => !_early.contains(row.session.id) && !_messages.searching(row.computer)).toList();
    final projects = _projects(strings);
    final visible = early.take(_shown);
    final hidden = early.length - _shown;
    return [
      for (final row in visible)
        if (!(row.session.archived ?? false)) _Row(row),
      if (hidden > 0) _MoreRow(strings.showMore(min(hidden, _step)), onTap: () => setState(() => _shown += _step)),
      ...projects,
      for (final row in visible)
        if (row.session.archived ?? false) _Row(row),
      if (hits.isNotEmpty) _Heading(strings.searchMessages),
      for (final (index, hit) in hits.indexed) ...[
        MessageHitRow(
          hit,
          session: _sessionOf(hit),
          selected: hit.match == _opened && AppShell.viewing(context, hit.computer, hit.match.sessionId),
          onTap: () => _openHit(hit),
        ),
        if (_messages.hasMoreInside(hits, index))
          _MoreRow(strings.searchInside, onTap: () => _messages.searchInside(hit)),
      ],
      if (_messages.canLoadEarlier) _MoreRow(strings.searchEarlier, onTap: _messages.loadEarlier),
      if (late.isNotEmpty) _Heading(strings.tasks),
      for (final row in late) _Row(row),
      if (_messages.busy && (found.isNotEmpty || projects.isNotEmpty || hits.isNotEmpty))
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            spacing: 8,
            children: [
              const Spinner(),
              Expanded(child: Text(strings.searchBusy, style: context.sizes.meta(context.colors.textTertiary))),
            ],
          ),
        ),
    ];
  }

  List<_Item> _taskRows(Strings strings) => [
    for (final task in widget.computers.tasks().listed)
      if (!task.isSubagent)
        (
          title: titleOf(strings, task),
          computer: task.computer,
          session: task.session,
          project: task.project,
          branch: task.branch,
          harness: task.harness,
          isAgent: task.isAgent,
          attention: task.needsUser || task.status == TaskStatus.unread,
          at: task.latest,
          onRestore: null,
        ),
  ];

  List<_Item> _archivedRows(Strings strings) => [
    for (final MapEntry(key: computer, value: list) in _lists.entries)
      if (widget.computers.shown.contains(computer))
        for (final session in list.sessions)
          if (session.kind != SessionKind.subagent && (session.archived ?? false))
            (
              title: switch (session.title) {
                null || '' => strings.untitledTask,
                final title => title,
              },
              computer: computer,
              session: session,
              project: projectOf(computer, session.projectId),
              branch: computer.branchOf(session),
              harness: computer.harnesses[session.runtimeId],
              isAgent: computer.coordinates(session),
              attention: false,
              at: session.updatedAt ?? session.createdAt ?? 0,
              onRestore: widget.archived && computer.manageable ? () => _restore(computer, session) : null,
            ),
  ];
}

typedef _Item = ({
  String title,
  Computer computer,
  Session session,
  Project? project,
  String? branch,
  String? harness,
  bool isAgent,
  bool attention,
  int at,
  VoidCallback? onRestore,
});

class _Row extends StatelessWidget {
  const _Row(this.item, {this.tagged = true});

  final _Item item;

  /// 已归档的写明。只列已归档的页面里不用。
  final bool tagged;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final (:title, :computer, :session, :project, :branch, :harness, :isAgent, :attention, :at, :onRestore) = item;
    final row = TallRow(
      x: 16,
      avatar: TaskFace(
        computer,
        session,
        project: project,
        harness: harness,
        isAgent: isAgent,
        size: context.sizes.avatar,
      ),
      name: title,
      beside: tagged && (session.archived ?? false) ? strings.archivedTasks : null,
      emphasized: isAgent || attention,
      time: clock(at, DateTime.now()),
      below: isAgent
          ? Text(computer.host.name)
          : WhereLine(project: project?.name ?? strings.noProject, branch: branch, computer: computer),
      selected: AppShell.viewing(context, computer, session.id),
      onTap: () => SessionPage.open(context, computer, session),
    );
    if (onRestore == null) return row;
    return Row(
      children: [
        Expanded(child: row),
        TextButton(
          onPressed: onRestore,
          child: Semantics(label: strings.restoreTask(title), excludeSemantics: true, child: Text(strings.restore)),
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Semantics(
      header: true,
      child: Text(text, style: context.sizes.meta(context.colors.textTertiary, weight: FontWeight.w600)),
    ),
  );
}

/// 继续列出更多的一行。
class _MoreRow extends StatelessWidget {
  const _MoreRow(this.text, {required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => RowInk(
    side: AppShell.sideOf(context),
    onTap: onTap,
    child: Container(
      constraints: BoxConstraints(minHeight: max(44, context.sizes.row)),
      padding: EdgeInsets.only(left: 16 + context.sizes.avatar + tallGap, right: 16),
      alignment: Alignment.centerLeft,
      child: Text(text, style: context.sizes.ui(context.colors.textSecondary)),
    ),
  );
}
