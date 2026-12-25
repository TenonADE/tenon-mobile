import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/timeline.dart';
import 'brief.dart';
import 'delegation_brief.dart';
import 'markdown.dart';
import 'question_batch_card.dart';
import 'question_card.dart';
import 'request_rows.dart';
import 'session_page.dart';
import 'step_rows.dart';
import 'theme.dart';
import 'topic_rows.dart';
import 'wall.dart';

/// 消息流里的一行，条目内容变化时只重建自己。
class ItemRow extends StatelessWidget {
  const ItemRow(this.row, this.timeline, {super.key});

  final TimelineRow row;
  final Timeline timeline;

  @override
  Widget build(BuildContext context) {
    // 审批的内容取自对应的工具条目，它可能在审批之后才补全。它晚到时行有增减，整个列表会重建，这里重新取到。
    final tool = switch (row.entries.first.value) {
      ApprovalItem(:final parentItemId) => timeline.entry(parentItemId),
      _ => null,
    };
    return ListenableBuilder(
      listenable: Listenable.merge([...row.entries, tool]),
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final item = row.entries.first.value;
    return switch (item) {
      ToolItem() || ReasoningItem() => StepsRow(row.id, [for (final entry in row.entries) entry.value], timeline),
      UserMessageItem() => timeline.isIncoming(item) ? _Incoming(item, timeline) : _UserMessage(item),
      AgentMessageItem(:final text) => MarkdownText(text),
      PlanItem() => _Plan(item),
      ErrorItem(:final message) => _ErrorCard(message),
      NoticeItem(:final text) => InfoLine(PhosphorIcons.info, text, maxLines: null),
      ApprovalItem() => ApprovalCard(
        item,
        tool: timeline.item(item.parentItemId),
        incomplete: timeline.incomplete(item),
      ),
      QuestionItem() => QuestionCard(item),
      QuestionBatchItem() => QuestionBatchCard(item),
      SubagentItem() => _Subagent(item),
      DelegationItem() =>
        isWaiting(item) ? DelegationCard(item, incomplete: timeline.incomplete(item)) : DelegationBrief(item),
      HandoffItem() => Center(
        child: WallNote(child: Text(strings.handoff, style: context.sizes.meta(colors.textSecondary))),
      ),
      ContextRefreshItem(:final status) => InfoLine(
        PhosphorIcons.stack,
        status == ContextRefreshItemStatus.failed ? strings.contextRefreshFailed : strings.contextRefreshDone,
      ),
      CompactionItem(:final status) => InfoLine(
        PhosphorIcons.arrowsInLineVertical,
        status == ItemStatus.running ? strings.compactionRunning : strings.compactionDone,
      ),
      PluginActivityItem(:final pluginId, :final phase, :final status) => InfoLine(
        PhosphorIcons.puzzlePiece,
        strings.pluginActivity(
          switch (_pluginName(context, pluginId)) {
            null => strings.plugin,
            final name => strings.pluginNamed(name),
          },
          phase.value,
          strings.itemStatus(status.value),
        ),
        color: status == PluginActivityItemStatus.failed ? colors.error : null,
      ),
      TopicProposalItem() => TopicProposal(item),
      TopicResultItem() => TopicResult(item, timeline),
    };
  }
}

String firstLine(String text) => text.trim().split('\n').first;

/// 次要条目的一行说明，下面可选一段弱化的正文。
class InfoLine extends StatelessWidget {
  const InfoLine(this.icon, this.text, {super.key, this.detail, this.color, this.maxLines = 2});

  final IconData icon;
  final String text;
  final String? detail;
  final Color? color;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 15, color: color ?? colors.textTertiary),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                text,
                maxLines: maxLines,
                overflow: maxLines == null ? null : TextOverflow.ellipsis,
                style: context.sizes.meta(color ?? colors.textSecondary),
              ),
              if (detail case final detail?) Text(detail, style: context.sizes.meta(colors.textTertiary)),
            ],
          ),
        ),
      ],
    );
  }
}

String? _pluginName(BuildContext context, String id) =>
    SessionScope.of(context).computer.pluginName(id, Localizations.localeOf(context).languageCode);

/// 点开另一个对话的一行说明，[onTap] 为 null 时没有可以打开的。
class _LinkLine extends StatelessWidget {
  const _LinkLine(this.icon, this.text, {this.detail, this.color, required this.onTap});

  final IconData icon;
  final String text;
  final String? detail;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: TenonRadius.md,
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: InfoLine(icon, text, detail: detail, color: color),
          ),
          if (onTap != null) Icon(PhosphorIcons.caretRight, size: 14, color: context.colors.textTertiary),
        ],
      ),
    ),
  );
}

/// 助手自带的子助手，点开看它的会话。它的审批和提问只在那里能处理。
class _Subagent extends StatelessWidget {
  const _Subagent(this.item);

  final SubagentItem item;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final SubagentItem(:childSessionId, :status, :task, :reason) = item;
    final title = firstLine(task.isEmpty ? reason ?? '' : task);
    final computer = SessionScope.of(context).computer;
    return ListenableBuilder(
      listenable: computer,
      builder: (context, _) {
        final waiting = computer.waitingIn(childSessionId);
        final running = const {'pending', 'running'}.contains(status.value);
        // 刚创建时列表可能还没更新。
        final child = computer.sessions?.where((session) => session.id == childSessionId).firstOrNull;
        return _LinkLine(
          PhosphorIcons.robot,
          strings.subagent(waiting ? strings.statusWaiting : strings.itemStatus(status.value), title),
          detail: running && !RequestScope.of(context).live ? strings.lastSynced : null,
          color: waiting ? context.colors.waiting : null,
          onTap: child == null ? null : () => SessionPage.open(context, computer, child, title: title),
        );
      },
    );
  }
}

/// 插件、其他对话和派出的任务发来的消息，写明来自谁。查不到名字时只写类别。
class _Incoming extends StatelessWidget {
  const _Incoming(this.item, this.timeline);

  final UserMessageItem item;
  final Timeline timeline;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final computer = SessionScope.of(context).computer;
    return ListenableBuilder(
      listenable: computer,
      builder: (context, _) {
        final UserMessageItem(:origin) = item;
        final plugin = origin == null ? timeline.wakeOf(item) : origin.pluginId;
        if (plugin != null) {
          return _card(context, PhosphorIcons.puzzlePiece, switch (_pluginName(context, plugin)) {
            null => strings.fromPluginUnknown,
            final name => origin == null ? strings.pluginWake(name) : strings.fromPlugin(name),
          });
        }
        final task = timeline.delegation(origin!.delegationId ?? '');
        final from = computer.find(origin.sessionId ?? task?.delegation.childSessionId ?? '');
        final name = from?.session.title ?? '';
        final open = from == null ? null : () => SessionPage.open(context, from.computer, from.session);
        if (origin.kind == UserMessageItemOriginKind.delegation) {
          final text = task == null ? strings.fromTaskUnknown : strings.fromTask(firstLine(task.task));
          return _card(context, PhosphorIcons.paperPlaneTilt, text, onTap: open);
        }
        return _card(
          context,
          PhosphorIcons.chatText,
          name.isNotEmpty
              ? strings.fromChat(name)
              : origin.remote == true
              ? strings.fromChatElsewhere
              : strings.fromChatUnknown,
          onTap: open,
        );
      },
    );
  }

  Widget _card(BuildContext context, IconData icon, String source, {VoidCallback? onTap}) => InkWell(
    borderRadius: TenonRadius.md,
    onTap: onTap,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(child: InfoLine(icon, source)),
            if (onTap != null) Icon(PhosphorIcons.caretRight, size: 14, color: context.colors.textTertiary),
          ],
        ),
        LongText('${item.id}/text', item.text),
      ],
    ),
  );
}

class _UserMessage extends StatelessWidget {
  const _UserMessage(this.item);

  final UserMessageItem item;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final references = (item.references?.length ?? 0) + (item.remoteReferences?.length ?? 0);
    final notes = [
      if (item.replyFrom != null) strings.replyFromTask,
      if (references > 0) strings.references(references),
      for (final attachment in item.attachments ?? const <Attachment>[]) attachment.name,
    ];
    return Bubble(
      spokenText(item),
      notes: notes,
      time: switch (item.startedAt) {
        null => null,
        final at => _sentAt(at),
      },
    );
  }

  static String _sentAt(int at) {
    final time = DateTime.fromMillisecondsSinceEpoch(at);
    final minutes = '${'${time.hour}'.padLeft(2, '0')}:${'${time.minute}'.padLeft(2, '0')}';
    return DateUtils.isSameDay(time, DateTime.now()) ? minutes : '${time.month}/${time.day} $minutes';
  }
}

/// 靠右的我的消息，[notes] 是写在前面的说明。
class Bubble extends StatelessWidget {
  const Bubble(this.text, {super.key, this.notes = const [], this.time});

  final String text;
  final List<String> notes;
  final String? time;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Align(
      alignment: Alignment.centerRight,
      child: FractionallySizedBox(
        widthFactor: 0.84,
        child: Align(
          alignment: Alignment.centerRight,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(color: colors.mine, borderRadius: TenonRadius.lg, boxShadow: colors.shadow1),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                for (final note in notes) Text(note, style: context.sizes.meta(colors.textSecondary)),
                // 时间接在文字后面，放不下时换到下一行的右边。
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 8,
                  children: [
                    if (text.isNotEmpty) Text(text, style: context.sizes.body(colors.textPrimary)),
                    if (time case final time?) Text(time, style: context.sizes.micro(colors.textSecondary)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Plan extends StatelessWidget {
  const _Plan(this.item);

  final PlanItem item;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(strings.plan, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
        if (item.text case final text? when text.isNotEmpty) MarkdownText(text),
        for (final PlanStep(:text, :status) in item.steps)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Padding(padding: const EdgeInsets.only(top: 2), child: _stepIcon(strings, colors, status)),
              Expanded(
                child: Text(
                  text,
                  style: context.sizes.ui(status == ItemStatus.running ? colors.textPrimary : colors.textSecondary),
                ),
              ),
            ],
          ),
      ],
    );
  }

  static Icon _stepIcon(Strings strings, TenonColors colors, ItemStatus status) {
    final (icon, color) = switch (status) {
      ItemStatus.pending => (PhosphorIcons.circle, colors.starting),
      ItemStatus.running => (PhosphorIcons.radioButtonFill, colors.running),
      ItemStatus.completed => (PhosphorIcons.checkCircle, colors.success),
      ItemStatus.failed => (PhosphorIcons.xCircle, colors.error),
      ItemStatus.cancelled => (PhosphorIcons.prohibit, colors.interrupted),
    };
    return Icon(icon, size: 16, color: color, semanticLabel: strings.itemStatus(status.value));
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: colors.errorSurface, borderRadius: TenonRadius.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Icon(PhosphorIcons.warningCircle, size: 17, color: colors.error),
          Expanded(child: Text(message, style: context.sizes.ui(colors.textPrimary))),
        ],
      ),
    );
  }
}

/// 消息流末尾：正在处理，上一轮没有正常结束的原因，或者后台还在跑。
class TurnStatus extends StatelessWidget {
  const TurnStatus(this.timeline, {super.key});

  final Timeline timeline;

  /// 等用户处理时由审批和提问条目说明，这里不显示。
  static bool visible(Timeline timeline, {required bool live}) =>
      timeline.activeTurnId != null ? !live || !timeline.waiting : timeline.background || _interrupted(timeline);

  static bool _interrupted(Timeline timeline) =>
      (timeline.lastEnd?.status ?? EndStatus.completed) != EndStatus.completed;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final live = RequestScope.of(context).live;
    if (timeline.activeTurnId != null) {
      if (!live) return InfoLine(PhosphorIcons.cloudSlash, strings.workingStale);
      return Row(
        spacing: 8,
        children: [
          const Spinner(),
          Text(strings.working, style: context.sizes.meta(context.colors.textTertiary)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (_interrupted(timeline)) _reason(strings),
        if (timeline.background)
          live
              ? InfoLine(PhosphorIcons.hourglass, strings.background)
              : InfoLine(PhosphorIcons.cloudSlash, strings.backgroundStale),
      ],
    );
  }

  Widget _reason(Strings strings) {
    final (turnId: _, :status, :error, :reason) = timeline.lastEnd!;
    if (status == EndStatus.cancelled) return InfoLine(PhosphorIcons.prohibit, strings.turnCancelled);
    // 原因常常已经写成一条错误，不重复显示。
    final last = timeline.rows.lastOrNull?.entries.last.value;
    final repeated = last is ErrorItem && last.message == reason;
    return _ErrorCard([strings.turnError(error?.kind.value ?? 'other'), if (!repeated) ?reason].join('\n'));
  }
}

class Spinner extends StatelessWidget {
  const Spinner({super.key});

  @override
  Widget build(BuildContext context) =>
      SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: context.colors.running));
}
