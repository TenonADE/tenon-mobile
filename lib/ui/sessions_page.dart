import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computers.dart';
import '../state/session_groups.dart';
import 'connection_notice.dart';
import 'new_task_page.dart';
import 'section.dart';
import 'session_page.dart';
import 'theme.dart';

/// 所有已配对电脑上的任务。
class SessionsPage extends StatefulWidget {
  const SessionsPage(this.computers, {super.key});

  final Computers computers;

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  /// 只看这一台电脑，为 null 时看全部。
  String? _filter;

  /// 让“几分钟前”跟着时间走。
  late final Timer _clock = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _clock;
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final all = widget.computers.all;
    final many = all.length > 1;
    // 筛选的电脑可能已被移除。
    final filter = all.any((computer) => computer.host.id == _filter) ? _filter : null;
    final shown = [
      for (final computer in all)
        if (filter == null || computer.host.id == filter) computer,
    ];
    final groups = groupSessions(shown);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Row(
              children: [
                Expanded(child: PageTitle(strings.tasks)),
                IconButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(builder: (_) => NewTaskPage(widget.computers, hostId: filter)),
                  ),
                  tooltip: strings.newTask,
                  icon: Icon(Icons.add, size: 24, color: context.colors.accent),
                ),
              ],
            ),
            if (many) _filters(strings, filter),
            for (final computer in shown)
              if (!many || !computer.healthy) ConnectionNotice(computer),
            for (final group in groups) _Group(group, showComputer: many),
            if (groups.isEmpty)
              EmptyHint(strings.noTasks, strings.noTasksHint, loading: shown.any((computer) => computer.loading)),
          ],
        ),
      ),
    );
  }

  Widget _filters(Strings strings, String? filter) {
    final colors = context.colors;
    Widget chip(String? id, String label, [ConnectionStatus? status]) {
      final selected = filter == id;
      return ChoiceChip(
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => setState(() => _filter = id),
        avatar: status == null ? null : Dot(connectionColor(colors, status)),
        label: Text(label),
        labelStyle: TextStyle(fontSize: 12.5, color: selected ? colors.accentText : colors.textSecondary),
        backgroundColor: colors.raised,
        selectedColor: colors.accent,
        side: BorderSide(color: selected ? colors.accent : colors.borderDefault),
        shape: const StadiumBorder(),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          spacing: 6,
          children: [
            chip(null, strings.allComputers),
            for (final computer in widget.computers.all) chip(computer.host.id, computer.host.name, computer.status),
          ],
        ),
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.group, {required this.showComputer});

  final SessionGroup group;
  final bool showComputer;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final title = switch (group.kind) {
      SessionGroupKind.pinned => strings.pinned,
      SessionGroupKind.project => group.name!,
      SessionGroupKind.other => strings.otherProject,
      SessionGroupKind.noProject => strings.noProject,
    };
    final computer = showComputer ? group.computer?.host.name : null;
    return Section(
      title: computer == null ? title : '$title · $computer',
      icon: group.kind == SessionGroupKind.pinned ? Icons.star_outline : Icons.folder_outlined,
      children: [for (final row in group.rows) _Row(row)],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.row);

  final SessionRow row;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final (:computer, :session, :depth) = row;
    final online = computer.status == ConnectionStatus.open;
    final waiting = computer.waitingIn(session.id);
    final activity = computer.activityOf(session.id);
    final (color, label) = waiting
        ? (colors.waitingDot, strings.statusWaiting)
        : activity == null
        ? (colors.starting, null)
        : switch (activity.status) {
            null => (colors.starting, strings.statusNotStarted),
            ExecutionStatus.running => (colors.running, strings.statusRunning),
            ExecutionStatus.completed => (colors.success, strings.statusCompleted),
            ExecutionStatus.failed => (colors.error, strings.statusFailed),
            ExecutionStatus.cancelled => (colors.interrupted, strings.statusCancelled),
          };
    // 断线时状态是上次的，一并标出来。
    final detail = [?label, if (!online) strings.statusOffline].join(' · ');
    final title = session.title ?? '';
    return InkWell(
      onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => SessionPage(computer, session))),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14 + 14.0 * depth.clamp(0, 3), 10, 14, 10),
        child: Row(
          spacing: 10,
          children: [
            Dot(online ? color : colors.interrupted),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    title.isEmpty ? strings.untitledTask : title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, color: colors.textPrimary),
                  ),
                  if (detail.isNotEmpty)
                    Text(
                      detail,
                      style: TextStyle(fontSize: 12, color: online && waiting ? colors.waiting : colors.textTertiary),
                    ),
                ],
              ),
            ),
            Text(_ago(strings, computer.activeAt(session)), style: TextStyle(fontSize: 11, color: colors.textTertiary)),
          ],
        ),
      ),
    );
  }

  static String _ago(Strings strings, int at) {
    if (at == 0) return '';
    final elapsed = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at));
    if (elapsed.inMinutes < 1) return strings.justNow;
    if (elapsed.inHours < 1) return strings.minutesAgo(elapsed.inMinutes);
    if (elapsed.inDays < 1) return strings.hoursAgo(elapsed.inHours);
    return strings.daysAgo(elapsed.inDays);
  }
}
