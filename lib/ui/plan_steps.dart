import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/conversation.dart';
import '../state/timeline.dart';
import 'theme.dart';

/// 断线时这一轮还没结束，只知道上次同步时的状态。
bool _isStale(PlanItem plan, Timeline timeline, bool live) => !live && timeline.endOf(plan) == null;

int _doneOf(List<PlanStep> steps) => steps.where((step) => step.status == ItemStatus.completed).length;

/// 计划的全部步骤，消息流和顶栏点开的弹层共用。
class PlanSteps extends StatelessWidget {
  const PlanSteps(this.plan, this.timeline, {super.key, required this.live});

  final PlanItem plan;
  final Timeline timeline;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = context.sizes.ui(colors.textSecondary);
    final stale = _isStale(plan, timeline, live);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        for (final PlanStep(:text, :status) in timeline.stepsOf(plan))
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              // 和第一行文字居中对齐。
              SizedBox(
                height: MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!,
                child: _StepIcon(status, stale: stale, size: 16),
              ),
              Expanded(
                child: Text(
                  text,
                  style: status == ItemStatus.running ? style.copyWith(color: colors.textPrimary) : style,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _StepIcon extends StatelessWidget {
  const _StepIcon(this.status, {required this.stale, required this.size});

  final ItemStatus status;
  final bool stale;
  final double size;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    if (stale && status == ItemStatus.running) {
      return Icon(
        PhosphorIcons.cloudSlash,
        size: size,
        color: colors.textTertiary,
        semanticLabel: strings.workingStale,
      );
    }
    final (icon, color) = switch (status) {
      ItemStatus.pending => (PhosphorIcons.circle, colors.starting),
      ItemStatus.running => (PhosphorIcons.radioButtonFill, colors.running),
      ItemStatus.completed => (PhosphorIcons.checkCircle, colors.success),
      ItemStatus.failed => (PhosphorIcons.xCircle, colors.error),
      ItemStatus.cancelled => (PhosphorIcons.prohibit, colors.interrupted),
    };
    return Icon(icon, size: size, color: color, semanticLabel: strings.itemStatus(status.value));
  }
}

/// 顶栏里的标题。有计划要显示时交给 [builder] 一行进度，点标题从底部弹出全部步骤，弹层里另写 [where]。
class PlanTap extends StatelessWidget {
  const PlanTap(this.conversation, {super.key, required this.where, required this.builder});

  final Conversation conversation;
  final Widget where;
  final Widget Function(BuildContext context, Widget? plan) builder;

  @override
  Widget build(BuildContext context) {
    final timeline = conversation.timeline;
    if (timeline == null) return builder(context, null);
    return ListenableBuilder(
      listenable: Listenable.merge(timeline.plans),
      builder: (context, _) => switch (timeline.plan) {
        null => builder(context, null),
        final plan => Semantics(
          button: true,
          child: InkWell(
            onTap: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              constraints: const BoxConstraints(maxWidth: 640),
              builder: (_) => _PlanSheet(conversation, plan, where: where),
            ),
            child: builder(context, _PlanLine(plan, timeline, live: conversation.live)),
          ),
        ),
      },
    );
  }
}

/// 做完几步、共几步，以及正在做的那一步。
class _PlanLine extends StatelessWidget {
  const _PlanLine(this.plan, this.timeline, {required this.live});

  final PlanItem plan;
  final Timeline timeline;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final steps = timeline.stepsOf(plan);
    final stale = _isStale(plan, timeline, live);
    final current =
        steps.where((step) => step.status == ItemStatus.running).firstOrNull ??
        steps.where((step) => step.status != ItemStatus.completed).firstOrNull;
    final status = switch (timeline.endOf(plan)) {
      null => current?.status ?? ItemStatus.completed,
      final end => ItemStatus.fromJson(end.value),
    };
    final ending = switch (timeline.endOf(plan)) {
      EndStatus.cancelled => strings.turnCancelled,
      EndStatus.failed => strings.itemStatus('failed'),
      _ => current == null ? strings.itemStatus('completed') : null,
    };
    final done = _doneOf(steps);
    return Semantics(
      label: strings.planProgress(
        done,
        steps.length,
        stale ? strings.workingStale : ending ?? '${strings.itemStatus(status.value)} · ${current!.text}',
      ),
      excludeSemantics: true,
      child: Row(
        children: [
          _StepIcon(status, stale: stale, size: 14),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              '$done/${steps.length} · ${stale ? strings.chatLinkStatus('stale') : ending ?? current!.text}',
              style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
            ),
          ),
          const SizedBox(width: 4),
          Icon(PhosphorIcons.caretDown, size: 14, color: context.colors.textTertiary),
        ],
      ),
    );
  }
}

/// 和顶栏显示同一份计划，顶栏不再显示时自动关掉。
class _PlanSheet extends StatefulWidget {
  const _PlanSheet(this.conversation, this.opened, {required this.where});

  final Conversation conversation;
  final PlanItem opened;
  final Widget where;

  @override
  State<_PlanSheet> createState() => _PlanSheetState();
}

class _PlanSheetState extends State<_PlanSheet> {
  /// 最近显示的计划，关闭的动画里仍显示它。
  late PlanItem _plan = widget.opened;

  /// 用户可能刚好自己关了，不能多退一页。
  void _close(Duration _) {
    if (mounted && ModalRoute.of(context)!.isCurrent) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.conversation,
    builder: (context, _) {
      final timeline = widget.conversation.timeline!;
      return ListenableBuilder(
        listenable: Listenable.merge(timeline.plans),
        builder: (context, _) {
          if (timeline.plan case final plan?) {
            _plan = plan;
          } else {
            WidgetsBinding.instance.addPostFrameCallback(_close);
          }
          final colors = context.colors;
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
              children: [
                Text(
                  '${Strings.of(context).plan} ${_doneOf(timeline.stepsOf(_plan))}/${_plan.steps.length}',
                  style: context.sizes.title(colors.textPrimary),
                ),
                const SizedBox(height: 2),
                DefaultTextStyle.merge(
                  style: context.sizes.meta(colors.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  child: widget.where,
                ),
                const SizedBox(height: 14),
                PlanSteps(_plan, timeline, live: widget.conversation.live),
              ],
            ),
          );
        },
      );
    },
  );
}
