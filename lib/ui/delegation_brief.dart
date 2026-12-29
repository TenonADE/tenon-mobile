import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import 'brief.dart';
import 'choose.dart';
import 'handoff_entries.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'markdown.dart';
import 'request_rows.dart';
import 'session_page.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// 委派标题进入子对话，展开按钮只控制这一条的正文和详情。
class DelegationBrief extends StatelessWidget {
  const DelegationBrief(this.item, {super.key});

  final DelegationItem item;

  @override
  Widget build(BuildContext context) {
    final computer = SessionScope.of(context).computer;
    final peerId = item.delegation.targetPeerId;
    return ListenableBuilder(
      listenable: Listenable.merge([
        computer,
        RequestScope.of(context).conversation,
        if (peerId != null) computer.peer(peerId),
      ]),
      builder: (context, _) => _build(context, computer, peerId == null ? computer : computer.peer(peerId)),
    );
  }

  Widget _build(BuildContext context, Computer computer, Computer? target) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    final note = sizes.meta(colors.textSecondary);
    final DelegationItem(:id, :delegation, :task, :receipt, :pending, :takenOverBy) = item;
    final Delegation(:state, :permissionRequest, :targetPeerId, :projectId) = delegation;
    final child = childOf(computer, delegation);
    final harness = target?.harnesses[delegation.runtimeId] ?? permissionRequest?.harness;
    final assignee = delegation.partner?.name ?? (harness == null ? strings.assistant : capitalize(harness));
    final title = firstLine(task);
    final RequestScope(:conversation, :live, :online) = RequestScope.of(context);
    final canCancel = conversation.canCancel(item);
    final request = canCancel ? conversation.cancellation(delegation) : null;
    final cancelling = request != null && request.failure == null;
    final ended = const {DelegationState.completed, DelegationState.failed, DelegationState.cancelled}.contains(state);
    final offline = targetPeerId != null && target != null && !target.usable && !target.buffering;
    final result = receipt?.summary;
    // 本轮结束就显示结论状态。续聊会保留上轮回执，但不再提示用户处理上轮的决定。
    final currentResult = _currentResult(item);
    final issues = result?.openIssues ?? const <String>[];
    final failure = state == DelegationState.failed ? item.reason ?? receipt?.reason : null;
    final reply = receipt?.text.trim() ?? '';
    final summary = result?.text.trim() ?? '';
    final preview = summary.isEmpty ? reply : summary;
    final body = preview.isNotEmpty && preview != failure;
    final view = context.findAncestorStateOfType<TimelineViewState>();
    final open = view?.isOpen(id) ?? true;
    final (status, color) = delegationStatus(context, item, cancelling: cancelling);
    final permission = delegation.permissionMode ?? receipt?.permissionMode;
    final project = target?.projects.where((p) => p.id == projectId && p.kind != ProjectKind.scratch).firstOrNull;
    final details = [
      if (permission != null)
        '${strings.permission} · ${strings.permissionMode(permission.value.replaceAll('-', '_'))}',
      if (permissionRequest?.decision case final choice?)
        strings.delegationDecided(strings.approvalOption(choice.value)),
      if (delegation.effectiveAccess case final access?) strings.delegationAccess(access.name),
      if (project != null) '${strings.project} · ${project.name}',
      if (delegation.workspace case final workspace?) '${strings.delegationWorkspace} · ${workspace.path}',
      if (delegation.base case final base?) '${strings.delegationBase} · ${base.value}',
      if (takenOverBy == null)
        if (receipt != null && receipt.partial != true)
          receipt.deliveredToTurnId == null ? strings.delegationUndelivered : strings.delegationDelivered
        else if (receipt == null && ended && item.notification == DelegationNotification.none)
          strings.delegationNotSent,
      if (result?.submitted == false) strings.resultNotSubmitted,
    ];
    final toggle = !body && view != null && (details.isNotEmpty || issues.isNotEmpty || canCancel);
    final messages = [
      if (pending != null && pending.isNotEmpty)
        Text(
          targetPeerId != null && (child == null || offline)
              ? strings.delegationPendingRemote(pending.length)
              : child == null
              ? strings.delegationPendingOnly(pending.length)
              : strings.delegationPending(pending.length),
          style: sizes.meta(colors.waiting, weight: FontWeight.w600),
        ),
      if (currentResult?.decision case final decision?) NeedsDecision(decision),
      if (failure != null && failure.isNotEmpty) Text(failure, style: sizes.ui(colors.error)),
      if (state == DelegationState.unknown) Text(strings.delegationUnknownNote, style: note),
      if (delegation.cancelPending == true) Text(strings.delegationCancelPendingNote, style: note),
      if (request?.failure case final error?)
        Text(switch (error) {
          RequestFailed(error: CommandError(:final message)) => '${strings.cancelDelegationFailed} · $message',
          RequestFailed() => strings.cancelDelegationFailed,
          _ => strings.cancelDelegationUnconfirmed,
        }, style: sizes.meta(colors.error)),
      if (target == null)
        Text(strings.delegationUnpaired, style: note)
      else if (offline && state != DelegationState.unknown)
        Text(strings.delegationOffline, style: note),
      if (takenOverBy != null) HandoffLink(takenOverBy, task: true),
      if (body)
        if (open) MarkdownText(reply.isEmpty ? summary : reply, id: '$id/text', foreign: true) else _Preview(preview),
      if (issues.isNotEmpty)
        if (open) OpenIssues(issues) else Text('${strings.openIssues} ${issues.length}', style: note),
      if (open && details.isNotEmpty) Text(details.join('\n'), style: note),
      if (open && canCancel && !cancelling)
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: live && online ? () => conversation.cancelDelegation(delegation) : null,
            child: Text(strings.cancelDelegation),
          ),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          alignment: Alignment.centerRight,
          children: [
            InkWell(
              borderRadius: TenonRadius.md,
              onTap: child == null
                  ? null
                  : () => SessionPage.open(context, child.computer, child.session, title: title),
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    LineIcon(LineIcons.paperPlaneTilt, size: sizes.icon, color: colors.link),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                          ),
                          Text(
                            [
                              assignee,
                              if (targetPeerId != null) target?.host.name ?? strings.otherComputer,
                            ].join(' · '),
                            style: note,
                          ),
                          Text(status, style: sizes.meta(color, weight: FontWeight.w600)),
                          if (!live && !ended) Text(strings.lastSynced, style: note),
                          if (item.startedAt case final start? when item.endedAt != null || live && !ended)
                            _Elapsed(start, item.endedAt),
                        ],
                      ),
                    ),
                    if (toggle) SizedBox(width: child == null ? 44 : 52),
                    if (child != null) ...[
                      const SizedBox(width: 8),
                      LineIcon(LineIcons.caretRight, size: 16, color: colors.textTertiary),
                    ],
                  ],
                ),
              ),
            ),
            if (toggle)
              Positioned(
                right: child == null ? 4 : 44,
                width: 44,
                height: 44,
                child: IconButton(
                  tooltip: open ? strings.showLess : strings.delegationExpand,
                  icon: LineIcon(open ? LineIcons.caretUp : LineIcons.caretDown, size: 18, color: colors.textSecondary),
                  onPressed: () => view.toggle(context, id),
                ),
              ),
          ],
        ),
        if (messages.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, body && view != null ? 0 : 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: messages),
          ),
        if (body && view != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FoldButton(id, open: strings.showLess, closed: strings.delegationExpand),
            ),
          ),
      ],
    );
  }
}

/// 保留结论中的对话链接，收起时只露出两行。
class _Preview extends StatelessWidget {
  const _Preview(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final style = context.sizes.body(context.colors.textBody);
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: line * 2),
      child: SingleChildScrollView(
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        child: MarkdownText(text, foreign: true, selectable: false),
      ),
    );
  }
}

/// 只刷新进行中的计时，避免每秒重新排版回复。
class _Elapsed extends StatelessWidget {
  const _Elapsed(this.start, this.end);
  final int start;
  final int? end;

  @override
  Widget build(BuildContext context) => StreamBuilder<void>(
    stream: end == null ? Stream<void>.periodic(const Duration(seconds: 1)) : null,
    builder: (context, _) {
      final until = end ?? DateTime.now().millisecondsSinceEpoch;
      if (until < start) return const SizedBox.shrink();
      return Text(
        durationText(Strings.of(context), Duration(milliseconds: until - start)),
        style: context.sizes.meta(context.colors.textSecondary),
      );
    },
  );
}

ResultSummary? _currentResult(DelegationItem item) => switch (item.delegation.state) {
  DelegationState.reported || DelegationState.completed => item.receipt?.summary,
  _ => null,
};

(String, Color) delegationStatus(BuildContext context, DelegationItem item, {bool cancelling = false}) {
  final strings = Strings.of(context);
  final colors = context.colors;
  final delegation = item.delegation;
  final state = delegation.state;
  final currentResult = _currentResult(item);
  return switch (currentResult) {
    _ when cancelling => (strings.cancellingDelegation, colors.textSecondary),
    ResultSummary(decision: != null) => (strings.resultDecision, colors.waiting),
    ResultSummary(:final outcome?) when outcome != ResultOutcome.done => (
      strings.resultOutcome(outcome.value),
      colors.textSecondary,
    ),
    _ when delegation.cancelPending == true => (strings.delegationCancelPending, colors.textSecondary),
    _ => (strings.delegationStatus(state.value), delegationColor(colors, state) ?? colors.textSecondary),
  };
}

/// 执行派出的任务的对话。还没开始，或在没配对的电脑上时为 null。
({Computer computer, Session session})? childOf(Computer computer, Delegation delegation) {
  final Delegation(:targetPeerId, :childSessionId) = delegation;
  final target = targetPeerId == null ? computer : computer.peer(targetPeerId);
  final child = target?.sessions?.where((session) => session.id == childSessionId).firstOrNull;
  return child == null ? null : (computer: target!, session: child);
}

/// 派出的任务的状态颜色，橙色表示要用户处理或核对。
Color? delegationColor(TenonColors colors, DelegationState state) => switch (state) {
  DelegationState.awaitingInput || DelegationState.unknown => colors.waiting,
  DelegationState.completed => colors.success,
  DelegationState.failed => colors.error,
  _ => null,
};
