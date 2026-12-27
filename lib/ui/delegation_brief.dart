import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import 'brief.dart';
import 'choose.dart';
import 'item_rows.dart';
import 'markdown.dart';
import 'request_rows.dart';
import 'session_page.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// 派出的任务：做到哪了，在哪台电脑、由哪个 Agent 做，交回了什么。点开头打开那个对话。
class DelegationBrief extends StatelessWidget {
  const DelegationBrief(this.item, {super.key});

  final DelegationItem item;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final computer = SessionScope.of(context).computer;
    final live = RequestScope.of(context).live;
    final DelegationItem(:delegation, :task, :receipt, :pending, :reason) = item;
    return ListenableBuilder(
      listenable: Listenable.merge([computer, ?_peer(context)]),
      builder: (context, _) {
        final peerId = delegation.targetPeerId;
        final target = peerId == null ? computer : computer.peer(peerId);
        final harness = target?.harnesses[delegation.runtimeId];
        final child = childOf(computer, delegation);
        final decision = delegation.permissionRequest?.decision;
        final ended = const {
          DelegationState.completed,
          DelegationState.failed,
          DelegationState.cancelled,
        }.contains(delegation.state);
        final note = context.sizes.meta(colors.textSecondary);
        return BriefBox(
          children: [
            BriefHead(
              PhosphorIcons.paperPlaneTilt,
              firstLine(task),
              notes: [
                TextSpan(
                  text: delegation.cancelPending == true
                      ? strings.delegationCancelPending
                      : strings.delegationStatus(delegation.state.value),
                  style: TextStyle(color: delegationColor(colors, delegation.state), fontWeight: FontWeight.w600),
                ),
                if (!live && !ended) TextSpan(text: strings.lastSynced),
                if (delegation.partner case final partner?) ...[
                  TextSpan(text: strings.delegationToPartner(partner.name)),
                  if (harness != null) TextSpan(text: capitalize(harness)),
                ] else if (harness != null)
                  TextSpan(text: strings.delegationTo(capitalize(harness))),
                TextSpan(text: target?.host.name ?? strings.otherComputer),
                if (delegation.workspace != null) TextSpan(text: strings.delegationWorkspace),
                if (decision != null)
                  TextSpan(text: strings.delegationDecided(strings.delegationOption(decision.value))),
              ],
              onTap: child == null
                  ? null
                  : () => SessionPage.open(context, child.computer, child.session, title: firstLine(task)),
            ),
            if (pending != null && pending.isNotEmpty)
              Text(
                child == null
                    ? strings.delegationPendingOnly(pending.length)
                    : strings.delegationPending(pending.length),
                style: context.sizes.meta(colors.waiting, weight: FontWeight.w600),
              ),
            if (delegation.state == DelegationState.unknown) Text(strings.delegationUnknownNote, style: note),
            if (delegation.cancelPending == true) Text(strings.delegationCancelPendingNote, style: note),
            if (target == null) Text(strings.delegationUnpaired, style: note),
            ...switch (receipt) {
              // 拒绝授权的原因就是用户自己选的，不用再说。
              null => [if (reason != null && decision != DelegationDecision.deny) Text(reason, style: note)],
              DelegationReceipt(:final summary?) => _result(context, receipt, summary),
              _ => [
                Text(
                  [
                    firstLine(receipt.text),
                    receipt.reason ?? '',
                    strings.delegationNoReply,
                  ].firstWhere((text) => text.isNotEmpty),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: context.sizes.ui(colors.textBody),
                ),
              ],
            },
          ],
        );
      },
    );
  }

  Listenable? _peer(BuildContext context) => switch (item.delegation.targetPeerId) {
    null => null,
    final peerId => SessionScope.of(context).computer.peer(peerId),
  };

  /// 交回的结论。没有提交时是从最后的回复截取的，全文展开再看。
  List<Widget> _result(BuildContext context, DelegationReceipt receipt, ResultSummary summary) {
    final strings = Strings.of(context);
    final ResultSummary(:submitted, :outcome, :text, :openIssues, :decision) = summary;
    final fullId = '${item.id}/full';
    final open = context.findAncestorStateOfType<TimelineViewState>()?.isOpen(fullId) ?? false;
    return [
      // 正常做完的不用再说一遍，状态已经写在开头。
      if (outcome != ResultOutcome.done)
        Text(
          submitted && outcome != null ? strings.resultOutcome(outcome.value) : strings.resultNotSubmitted,
          style: context.sizes.meta(context.colors.textSecondary),
        ),
      if (open)
        MarkdownText(receipt.text, foreign: true)
      else
        LongText(
          '${item.id}/summary',
          [text, receipt.reason ?? '', strings.delegationNoReply].firstWhere((text) => text.isNotEmpty),
        ),
      if (openIssues?.isNotEmpty ?? false) OpenIssues(openIssues!),
      if (decision != null) NeedsDecision(decision),
      if (receipt.text.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: FoldButton(fullId, open: strings.resultBrief, closed: strings.resultFull),
        ),
    ];
  }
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
  DelegationState.running || DelegationState.reported => colors.link,
  DelegationState.awaitingInput || DelegationState.unknown => colors.waiting,
  DelegationState.completed => colors.success,
  DelegationState.failed => colors.error,
  _ => null,
};
