import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/timeline.dart';
import 'delegation_brief.dart';
import 'fold.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'session_page.dart';
import 'task_row.dart' show BackgroundDots;
import 'theme.dart';

class BackgroundBar extends StatefulWidget {
  const BackgroundBar(this.computer, this.timeline, this.sessionId, {required this.live, super.key});

  final Computer computer;
  final Timeline timeline;
  final String sessionId;
  final bool live;

  @override
  State<BackgroundBar> createState() => _BackgroundBarState();
}

typedef _Job = ({String name, int? start, BackgroundTask? task, DelegationItem? card});

class _BackgroundBarState extends State<BackgroundBar> {
  bool _open = false;
  final _stopping = <String>{};

  @override
  void didUpdateWidget(BackgroundBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.live || oldWidget.sessionId != widget.sessionId) {
      _stopping.clear();
      _open = false;
    }
    _stopping.removeWhere((id) => !widget.timeline.backgroundTasks.any((task) => task.id == id));
  }

  Future<void> _stop(String id) async {
    setState(() => _stopping.add(id));
    try {
      await widget.computer.client.request<Ok>(StopBackgroundTask(sessionId: widget.sessionId, taskId: id));
    } on Disconnected {
      if (mounted) setState(() => _stopping.remove(id));
    } on RequestFailed catch (error) {
      if (!mounted) return;
      setState(() => _stopping.remove(id));
      final text = Strings.of(context).stopFailed(error.toString());
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final timeline = widget.timeline;
    final jobs = <_Job>[
      for (final task in timeline.backgroundTasks) (name: task.name, start: task.startedAt, task: task, card: null),
      if (timeline.background && timeline.backgroundTasks.isEmpty)
        (name: strings.background, start: null, task: null, card: null),
      for (final item in timeline.activeDelegations)
        if (item.delegation.parentSessionId == widget.sessionId)
          (name: item.task, start: item.startedAt, task: null, card: item),
    ];
    if (jobs.isEmpty) return const SizedBox.shrink();
    if (!widget.live) {
      final first = jobs.first;
      final title = jobs.length > 1
          ? strings.backgroundLastCount(jobs.length)
          : first.task == null && first.card == null
          ? strings.backgroundStale
          : strings.backgroundLast(first.name);
      return _line(title, jobs.length > 1 ? null : _icon(first));
    }
    if (jobs.length == 1) return _row(jobs.single);
    jobs.sort((a, b) => (a.start ?? 0).compareTo(b.start ?? 0));
    return Column(
      children: [
        _line(
          strings.backgroundCount(jobs.length),
          null,
          onTap: () => setState(() => _open = !_open),
          trailing: FoldCaret(!_open, flip: true, size: context.sizes.icon),
        ),
        Fold(
          open: _open,
          builder: (context) => ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight:
                  (MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom).clamp(220.0, 880.0) *
                  .2,
            ),
            child: ListView.builder(
              primary: false,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: jobs.length,
              itemBuilder: (_, index) => _row(jobs[index]),
            ),
          ),
        ),
      ],
    );
  }

  LineIconData? _icon(_Job job) => switch (job.task?.kind) {
    BackgroundTaskKind.command => LineIcons.terminalWindow,
    BackgroundTaskKind.subagent => LineIcons.robot,
    BackgroundTaskKind.watch => LineIcons.eye,
    _ => job.card != null ? LineIcons.paperPlaneTilt : null,
  };

  Widget _row(_Job job) {
    final (:name, :task, :card, :start) = job;
    final strings = Strings.of(context);
    final computer = widget.computer;
    final child = switch ((card, task?.childSessionId)) {
      (final item?, _) => childOf(computer, item.delegation),
      (_, final id?) => computer.find(id, on: computer),
      _ => null,
    };
    final stopping = _stopping.contains(task?.id);
    final state = card?.delegation.state;
    final kind = card != null ? 'delegation' : task?.kind.name;
    final note = context.sizes.meta(context.colors.textSecondary);
    return Row(
      children: [
        Expanded(
          child: _line(
            name,
            _icon(job),
            label: kind == null ? null : strings.backgroundKind(kind),
            onTap: child == null ? null : () => SessionPage.open(context, child.computer, child.session, title: name),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (stopping)
                  Text(strings.backgroundStopping, style: note)
                else if (state == DelegationState.queued || state == DelegationState.awaitingInput)
                  Text(strings.delegationStatus(state!.value), style: note)
                else if (start != null)
                  StreamBuilder<void>(
                    stream: Stream<void>.periodic(const Duration(seconds: 1)),
                    builder: (context, _) => Text(
                      durationText(
                        strings,
                        Duration(milliseconds: max(0, DateTime.now().millisecondsSinceEpoch - start)),
                      ),
                      style: note,
                    ),
                  ),
                if (child != null) LineIcon(LineIcons.caretRight, size: context.sizes.icon),
              ],
            ),
          ),
        ),
        if (task != null && task.stoppable && computer.client.supports((features) => features.backgroundTasks))
          SizedBox(
            width: 44,
            height: TrayLine.height,
            child: IconButton(
              tooltip: strings.backgroundStop(name),
              padding: EdgeInsets.zero,
              icon: LineIcon(LineIcons.stop, size: context.sizes.icon),
              color: context.colors.textSecondary,
              onPressed: stopping || !computer.usable ? null : () => _stop(task.id),
            ),
          ),
      ],
    );
  }

  Widget _line(String title, LineIconData? icon, {String? label, VoidCallback? onTap, Widget? trailing}) => TrayLine(
    title,
    icon: icon == null
        ? Semantics(label: label, child: const BackgroundDots())
        : LineIcon(icon, size: context.sizes.icon, color: context.colors.background, semanticLabel: label),
    onTap: onTap,
    trailing: trailing,
  );
}

/// 输入框托盘顶上的一行：后台任务、委派和没开始的任务。
class TrayLine extends StatelessWidget {
  const TrayLine(this.title, {required this.icon, super.key, this.onTap, this.trailing});

  /// 低于 44，几行叠起来时中间才不会空出一大截。
  static const height = 36.0;

  final String title;
  final Widget icon;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: TenonRadius.md,
    child: Container(
      constraints: const BoxConstraints(minHeight: height),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        spacing: 8,
        children: [
          icon,
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.sizes.meta(context.colors.textSecondary),
            ),
          ),
          ?trailing,
        ],
      ),
    ),
  );
}
