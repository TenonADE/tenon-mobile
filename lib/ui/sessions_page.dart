import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computers.dart';
import '../state/session_activity.dart';
import '../state/session_groups.dart';
import 'connection_notice.dart';
import 'pair_page.dart';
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
    final colors = context.colors;
    final all = widget.computers.all;
    final many = all.length > 1;
    final shown = [
      for (final computer in all)
        if (_filter == null || computer.host.id == _filter) computer,
    ];
    final groups = groupSessions(shown);
    final loading = shown.any((computer) => computer.sessions == null && computer.error == null);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    strings.tasks,
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: colors.textPrimary),
                  ),
                ),
                IconButton(
                  onPressed: () =>
                      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PairPage(widget.computers))),
                  tooltip: strings.addComputer,
                  icon: Icon(Icons.add_to_queue, size: 20, color: colors.textSecondary),
                ),
              ],
            ),
            if (many) _filters(strings),
            for (final computer in shown)
              if (!many || computer.status != ConnectionStatus.open || computer.error != null)
                ConnectionNotice(computer),
            for (final group in groups) _Group(group, showComputer: many),
            if (groups.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 96),
                child: loading
                    ? const Center(child: CircularProgressIndicator())
                    : Column(
                        spacing: 6,
                        children: [
                          Text(strings.noTasks, style: TextStyle(fontSize: 15, color: colors.textPrimary)),
                          Text(strings.noTasksHint, style: TextStyle(fontSize: 13, color: colors.textTertiary)),
                        ],
                      ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _filters(Strings strings) {
    final colors = context.colors;
    Widget chip(String? id, String label, [ConnectionStatus? status]) {
      final selected = _filter == id;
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
    final colors = context.colors;
    final title = switch (group.kind) {
      SessionGroupKind.pinned => strings.pinned,
      SessionGroupKind.project => group.name!,
      SessionGroupKind.other => strings.otherProject,
      SessionGroupKind.noProject => strings.noProject,
    };
    final computer = showComputer ? group.computer?.host.name : null;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Row(
              spacing: 6,
              children: [
                Icon(
                  group.kind == SessionGroupKind.pinned ? Icons.star_outline : Icons.folder_outlined,
                  size: 14,
                  color: colors.textTertiary,
                ),
                Expanded(
                  child: Text(
                    computer == null ? title : '$title · $computer',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: colors.textTertiary),
                  ),
                ),
              ],
            ),
          ),
          Material(
            color: colors.raised,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: TenonRadius.xxl,
              side: BorderSide(color: colors.borderDefault),
            ),
            child: Column(
              children: [
                for (final (index, row) in group.rows.indexed) ...[
                  if (index > 0) Divider(height: 1, thickness: 1, color: colors.borderSubtle),
                  _Row(row),
                ],
              ],
            ),
          ),
        ],
      ),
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
    final status = computer.statusOf(session);
    final (color, label) = !online
        ? (colors.interrupted, strings.statusOffline)
        : switch (status) {
            null => (colors.starting, ''),
            SessionStatus.notStarted => (colors.starting, strings.statusNotStarted),
            SessionStatus.running => (colors.running, strings.statusRunning),
            SessionStatus.waiting => (colors.waitingDot, strings.statusWaiting),
            SessionStatus.completed => (colors.success, strings.statusCompleted),
            SessionStatus.failed => (colors.error, strings.statusFailed),
            SessionStatus.cancelled => (colors.interrupted, strings.statusCancelled),
          };
    final title = session.title ?? '';
    return InkWell(
      onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => SessionPage(computer, session))),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14 + 14.0 * depth.clamp(0, 3), 10, 14, 10),
        child: Row(
          spacing: 10,
          children: [
            Dot(color),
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
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      color: online && status == SessionStatus.waiting ? colors.waiting : colors.textTertiary,
                    ),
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
