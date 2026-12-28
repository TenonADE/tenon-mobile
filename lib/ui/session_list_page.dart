import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/tasks.dart';
import 'section.dart';
import 'session_page.dart';
import 'tall_row.dart';
import 'task_menus.dart';
import 'theme.dart';

/// 按标题、项目和电脑搜索任务。[archived] 为 true 时列出已归档的，可以恢复。
class SessionListPage extends StatefulWidget {
  const SessionListPage(this.computers, {super.key, this.archived = false});

  final Computers computers;
  final bool archived;

  @override
  State<SessionListPage> createState() => _SessionListPageState();
}

typedef _Archived = ({Session session, ActivitySummary? activity});

class _SessionListPageState extends State<SessionListPage> {
  final _query = TextEditingController();

  /// 各台电脑上已归档的，还没读到的没有。
  final _archived = <Computer, List<_Archived>>{};

  /// 各台电脑上次读已归档时的任务列表。列表更新后（恢复、别处归档、重新连上）重读。
  final _basis = <Computer, List<Session>?>{};

  @override
  void initState() {
    super.initState();
    if (!widget.archived) return;
    widget.computers.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.computers.removeListener(_load);
    _query.dispose();
    super.dispose();
  }

  void _load() {
    for (final computer in widget.computers.all) {
      if (!computer.manageable || computer.sessions == null || identical(_basis[computer], computer.sessions)) continue;
      _basis[computer] = computer.sessions;
      _read(computer);
    }
  }

  Future<void> _read(Computer computer) async {
    try {
      final result = await computer.client.request<ListSessionsResult>(const ListSessions(includeArchived: true));
      if (!mounted) return;
      final activities = {
        for (final activity in result.activities ?? const <ActivitySummary>[]) activity.sessionId: activity,
      };
      setState(() {
        _archived[computer] = [
          for (final session in result.sessions)
            if (session.kind != SessionKind.subagent && (session.archived ?? false))
              (session: session, activity: activities[session.id]),
        ];
      });
    } on Disconnected {
      // 重新连上后会再读。
    } on RequestFailed catch (error) {
      if (mounted) _tell(Strings.of(context).loadFailed(computer.host.name, '$error'));
    }
  }

  Future<void> _restore(Computer computer, _Archived item) async {
    final strings = Strings.of(context);
    // 归档前的结果不算新的，恢复后不进“待查看”。
    computer.markSeen(item.activity);
    try {
      await computer.client.request<Session>(UpdateSession(sessionId: item.session.id, archived: false));
    } on Disconnected {
      _tell(strings.changeInterrupted);
    } on RequestFailed catch (error) {
      _tell(strings.changeFailed('$error'));
    }
  }

  void _tell(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return Scaffold(
      backgroundColor: colors.sidebar,
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([widget.computers, _query]),
          builder: (context, _) {
            final computers = widget.computers.all;
            final rows = widget.archived ? _archivedRows(strings) : _taskRows(strings);
            final words = _query.text.trim().toLowerCase();
            final shown = [
              for (final row in rows)
                if ('${row.title} ${row.project?.name ?? strings.noProject} ${row.computer.host.name}'
                    .toLowerCase()
                    .contains(words))
                  row,
            ]..sort((a, b) => b.at.compareTo(a.at));
            final loading = widget.archived && computers.any((item) => item.manageable && _archived[item] == null);
            return Column(
              children: [
                PageBar(widget.archived ? strings.archivedTasks : strings.search),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: TextField(
                    controller: _query,
                    autofocus: !widget.archived,
                    style: context.sizes.ui(colors.textPrimary),
                    decoration: InputDecoration(
                      hintText: widget.archived ? strings.searchArchivedHint : strings.searchTasksHint,
                      hintStyle: TextStyle(color: colors.textTertiary),
                      prefixIcon: Icon(
                        PhosphorIcons.magnifyingGlass,
                        size: context.sizes.icon,
                        color: colors.textTertiary,
                      ),
                      isDense: true,
                      filled: true,
                      fillColor: colors.field,
                      border: const OutlineInputBorder(borderRadius: TenonRadius.full, borderSide: BorderSide.none),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 8),
                    itemCount: shown.isEmpty ? 1 : shown.length,
                    itemBuilder: (_, index) => shown.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                            child: Center(
                              child: loading
                                  ? const CircularProgressIndicator()
                                  : Text(
                                      widget.archived && rows.isEmpty ? strings.nothingArchived : strings.nothingFound,
                                      style: context.sizes.ui(colors.textTertiary),
                                    ),
                            ),
                          )
                        : _Row(shown[index]),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<_Item> _taskRows(Strings strings) => [
    for (final task in Tasks(widget.computers.all).all)
      if (!task.isSubagent)
        (
          title: titleOf(strings, task),
          computer: task.computer,
          session: task.session,
          project: task.project,
          branch: task.branch,
          harness: task.harness,
          isAgent: task.isAgent,
          at: task.latest,
          onRestore: null,
        ),
  ];

  List<_Item> _archivedRows(Strings strings) => [
    for (final MapEntry(key: computer, value: items) in _archived.entries)
      if (widget.computers.all.contains(computer))
        for (final item in items)
          (
            title: switch (item.session.title) {
              null || '' => strings.untitledTask,
              final title => title,
            },
            computer: computer,
            session: item.session,
            project: computer.projects
                .where((project) => project.id == item.session.projectId && project.kind != ProjectKind.scratch)
                .firstOrNull,
            branch: computer.branchOf(item.session),
            harness: computer.harnesses[item.session.runtimeId],
            isAgent: computer.coordinates(item.session),
            at: item.session.updatedAt ?? item.session.createdAt ?? 0,
            onRestore: computer.manageable ? () => _restore(computer, item) : null,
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
  int at,
  VoidCallback? onRestore,
});

class _Row extends StatelessWidget {
  const _Row(this.item);

  final _Item item;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final (:title, :computer, :session, :project, :branch, :harness, :isAgent, :at, :onRestore) = item;
    final row = TallRow(
      x: 16,
      avatar: TaskFace(
        computer,
        session,
        project: project,
        harness: harness,
        isAgent: isAgent,
        size: context.sizes.avatar,
        behind: context.colors.sidebar,
      ),
      name: title,
      time: clock(at, DateTime.now()),
      below: isAgent
          ? Text(computer.host.name)
          : WhereLine(project: project?.name ?? strings.noProject, branch: branch, computer: computer),
      onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => SessionPage(computer, session))),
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
