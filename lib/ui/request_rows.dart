import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../connection/identity.dart';
import '../l10n/strings.dart';
import '../state/conversation.dart';
import '../state/reply.dart';
import 'choose.dart';
import 'connection_notice.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'reply_card.dart';
import 'steady.dart';
import 'step_rows.dart';
import 'theme.dart';

/// 替别的会话显示时，是哪个对话的事，点它打开。
typedef RequestSource = ({String name, VoidCallback open});

/// 处理请求的卡片需要的会话信息。
class RequestScope extends InheritedWidget {
  const RequestScope({
    super.key,
    required this.conversation,
    required this.online,
    this.buffering = false,
    required this.live,
    required this.where,
    required this.nameOf,
    this.directory,
    this.source,
    required super.child,
  });

  final Conversation conversation;
  final bool online;
  final bool buffering;

  /// 内容是最新的。为 false 时各处的运行状态都是上次同步的，不播放动画，也不计时。
  final bool live;

  /// 在哪台电脑的哪个项目里执行。
  final String where;

  /// 按公钥查电脑的名称，查不到时为 null。
  final String? Function(String peerId) nameOf;

  /// 会话的工作目录，不知道时为 null。
  final String? directory;

  /// 显示在自己的会话里时为 null。
  final RequestSource? source;

  static RequestScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RequestScope>()!;

  @override
  bool updateShouldNotify(RequestScope old) =>
      online != old.online ||
      buffering != old.buffering ||
      live != old.live ||
      where != old.where ||
      directory != old.directory ||
      source?.name != old.source?.name;
}

/// 在别的设备上作答时，返回那台设备的名称。没有设备 ID 且名称相同的是这台手机。
String? answeredElsewhere(AnswerDevice? device) =>
    device == null || (device.deviceId == null && device.name == Identity.name) ? null : device.name;

/// 审批：等待时显示要确认的内容和选项，处理后收成一行。
class ApprovalCard extends StatelessWidget {
  const ApprovalCard(this.item, {super.key, required this.tool, required this.incomplete});

  final ApprovalItem item;

  /// 要确认的那次工具调用。
  final SessionItem? tool;

  /// 内容被截短，由用户决定要不要允许。
  final bool incomplete;

  static bool _allows(ApprovalDecision decision) =>
      decision != ApprovalDecision.deny && decision != ApprovalDecision.cancel;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final ApprovalItem(:status, :prompt, :decision, :decidedBy, :mcpServerName, :grant) = item;
    final tool = switch (this.tool) {
      final ToolItem tool => tool,
      _ => null,
    };
    final missing = incomplete || item.detailsOmitted == true;
    if (status != RequestStatus.pending) {
      final allowed = decision != null && _allows(decision);
      final device = answeredElsewhere(item.answeredOn);
      return InfoLine(
        allowed ? LineIcons.check : LineIcons.x,
        [
          if (decision == null)
            strings.requestExpired
          else if (device == null)
            strings.approvalDecision(decision.value)
          else
            strings.approvalDecisionOn(decision.value, device),
          if (decidedBy == ApprovalItemDecidedBy.unattended) strings.approvedUnattended,
          if (decidedBy == ApprovalItemDecidedBy.agent) strings.approvedByAgent,
          tool == null ? prompt : stepDetail(strings, tool),
        ].join(' · '),
        detail: decision == null ? strings.requestExpiredReason : item.decidedByAgent?.reason,
      );
    }
    final RequestScope(:where, :directory, conversation: Conversation(:sessionId)) = RequestScope.of(context);
    final note = context.sizes.meta(colors.textSecondary);
    // 命令可能晚于审批到达。
    final content = (item, tool);
    return RequestCard(
      itemId: item.id,
      content: content,
      title: strings.needsApproval,
      notes: [
        if (mcpServerName != null) strings.mcpServer(mcpServerName),
        if (item.reviewingSession != null) strings.approvalReviewing,
      ],
      prompt: prompt,
      body: (_, submit) => [
        ..._content(tool, directory),
        if (tool?.cwd case final cwd?) Text(strings.approvalCwd(displayPath(cwd, directory)), style: note),
        Text(where, style: note),
        if (grant != null) Text(_grant(strings, grant), style: note),
        // 命令可能很长，写在按钮旁边才看得到。
        if (missing)
          const _Incomplete()
        else if (_diffs(tool).any((diff) => diff.truncated))
          Text(strings.diffTruncated, style: note),
        ActionButtons([
          for (final option in ApprovalDecision.values)
            if (item.options.contains(option))
              ActionButton(
                strings.approvalOption(option.value),
                primary: option == ApprovalDecision.allowOnce,
                onPressed: submit == null
                    ? null
                    : () => submit(DecideApproval(sessionId: sessionId, approvalId: item.id, decision: option)),
              ),
        ]),
      ],
    );
  }

  List<DiffContent> _diffs(ToolItem? tool) => item.diffs ?? tool?.content.whereType<DiffContent>().toList() ?? const [];

  /// 要批准的具体内容，收到的全部列出，不折叠也不截断。
  List<Widget> _content(ToolItem? tool, String? directory) {
    final diffs = _diffs(tool);
    final paths = [
      for (final ToolLocation(:path, :line) in tool?.locations ?? const <ToolLocation>[])
        if (!diffs.any((diff) => diff.path == path)) displayPath(path, directory, line: line),
    ];
    final input = tool?.rawInput;
    final showInput =
        input != null &&
        tool!.command == null &&
        (const {ToolKind.search, ToolKind.fetch, ToolKind.other}.contains(tool.kind) ||
            paths.isEmpty && diffs.isEmpty) &&
        // 有的 Agent 已经把输入写进了说明。
        !item.prompt.contains(jsonEncode(input));
    return [
      if (tool?.command case final command?) CodeBox(command),
      for (final path in paths) CodeBox(path),
      for (final diff in diffs) DiffView(diff, full: true),
      if (showInput) CodeBox(const JsonEncoder.withIndent('  ').convert(input)),
    ];
  }

  /// 选了不只允许一次的选项后，Agent 会记住什么、对哪个范围生效。
  static String _grant(Strings strings, ApprovalGrant grant) {
    final what = [
      for (final ApprovalRule(:type, :value) in grant.rules) strings.grantRule(type.value, value),
      if (grant.acceptEdits == true) strings.grantEdits,
      for (final directory in grant.directories ?? const <String>[]) strings.grantDirectory(directory),
    ].join(strings.listSeparator);
    return [
      strings.grant(strings.approvalOption(grant.decision.value), what),
      if (grant.scope case final scope?) strings.grantScope(scope.value),
    ].join('\n');
  }
}

/// 内容被截短时的提醒。
class _Incomplete extends StatelessWidget {
  const _Incomplete();

  @override
  Widget build(BuildContext context) => Text(
    Strings.of(context).approvalIncomplete,
    style: context.sizes.ui(context.colors.error, weight: FontWeight.w600),
  );
}

/// 派活要创建更高权限的任务，等用户授权。
class DelegationCard extends StatelessWidget {
  const DelegationCard(this.item, {super.key, required this.incomplete});

  final DelegationItem item;

  /// 内容被截短，由用户决定要不要授权。
  final bool incomplete;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final DelegationItem(:delegation, :task) = item;
    final ask = delegation.permissionRequest!;
    final RequestScope(:nameOf, conversation: Conversation(:sessionId)) = RequestScope.of(context);
    String mode(DelegationPermissionMode mode) => strings.permissionMode(mode.value.replaceAll('-', '_'));
    final harness = capitalize(ask.harness);
    final text = context.sizes.ui(colors.textPrimary);
    return RequestCard(
      itemId: item.id,
      content: item,
      title: strings.needsAuthorization,
      prompt: switch ((delegation.partner, delegation.targetPeerId)) {
        (final partner?, _) => '${strings.delegationToPartner(partner.name)} · $harness',
        (null, null) => strings.delegationTo(harness),
        (null, final peerId?) => strings.delegationToTarget(harness, nameOf(peerId) ?? strings.otherComputer),
      },
      body: (_, submit) => [
        Text(strings.delegationMorePermission(mode(ask.parentMode), harness, mode(ask.requestedMode)), style: text),
        Text(task, style: text.copyWith(color: colors.textSecondary)),
        if (incomplete) const _Incomplete(),
        ActionButtons([
          for (final decision in DelegationDecision.values)
            ActionButton(
              strings.approvalOption(decision.value),
              primary: decision == DelegationDecision.allowOnce,
              onPressed: submit == null
                  ? null
                  : () =>
                        submit(DecideDelegation(sessionId: sessionId, delegationId: delegation.id, decision: decision)),
            ),
        ]),
        Text(strings.delegationSessionHint, style: context.sizes.meta(colors.textSecondary)),
      ],
    );
  }
}

/// 等待处理的请求：说明、内容、操作和提交状态。
class RequestCard extends StatelessWidget {
  const RequestCard({
    super.key,
    required this.itemId,
    required this.content,
    required this.title,
    this.notes = const [],
    this.canSkip = false,
    required this.prompt,
    required this.body,
  });

  final String itemId;

  /// 见 [WaitingCard.content]。
  final Object content;
  final String title;
  final List<String> notes;
  final bool canSkip;
  final String prompt;

  /// 内容和操作。[submit] 为 null 时正在提交或没连上电脑，不能提交。
  final List<Widget> Function(Reply reply, Future<bool> Function(Command command)? submit) body;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final RequestScope(:conversation, :online) = RequestScope.of(context);
    final reply = conversation.replyTo(itemId);
    return ListenableBuilder(
      listenable: reply,
      builder: (_, _) {
        final (status, statusColor) = switch (reply) {
          Reply(interrupted: true) => (strings.submitInterrupted, colors.textPrimary),
          Reply(busy: true) => (strings.submitting, colors.textSecondary),
          Reply(:final failure?) => (
            strings.submitFailed(
              failure is RequestFailed && failure.isCode('FrameTooLarge') ? strings.reasonTooLong : '$failure',
            ),
            colors.error,
          ),
          _ => (online ? null : strings.submitOffline, colors.textSecondary),
        };
        return WaitingCard(
          content: content,
          title: title,
          skipId: canSkip ? itemId : null,
          children: [
            Text(prompt, style: context.sizes.ui(colors.textPrimary)),
            for (final note in notes) Text(note, style: context.sizes.meta(colors.textSecondary)),
            ...body(reply, online && !reply.busy ? (command) => conversation.respond(itemId, command) : null),
            if (status != null)
              Semantics(liveRegion: true, child: Text(status, style: context.sizes.meta(statusColor))),
          ],
        );
      },
    );
  }
}

/// 等用户处理的卡片，橙点和橙色标题。替别的会话显示时先写是哪个对话。
class WaitingCard extends StatelessWidget {
  const WaitingCard({super.key, required this.content, required this.title, required this.children, this.skipId});

  final String? skipId;

  /// 要用户决定的内容。换了以后要重新看清再点。
  final Object content;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final RequestScope(:source, :conversation, :online) = RequestScope.of(context);
    return ReplyCard(
      // 换了内容就整张重建，按钮重新算刚出现，按下后还没松手的那一下作废。
      key: ValueKey(content),
      padding: EdgeInsets.fromLTRB(16, source == null ? 12 : 0, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (source != null) SourceLine(source),
          Row(
            spacing: 9,
            children: [
              Dot(colors.waitingDot),
              Expanded(
                child: Text(title, style: context.sizes.ui(colors.waiting, weight: FontWeight.w600)),
              ),
              if (skipId case final id? when conversation.supportsSkipping)
                Steady(
                  child: TextButton(
                    onPressed: online && !conversation.replyTo(id).busy ? () => conversation.skipQuestion(id) : null,
                    child: Text(Strings.of(context).questionSkip),
                  ),
                ),
            ],
          ),
          ...children,
        ],
      ),
    );
  }
}

/// 卡片开头写明是哪个对话的事，点它打开。
class SourceLine extends StatelessWidget {
  const SourceLine(this.source, {super.key});

  final RequestSource source;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: source.open,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Text(
              source.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.sizes.title(context.colors.textPrimary),
            ),
          ),
          LineIcon(LineIcons.caretRight, size: 16, color: context.colors.textTertiary),
        ],
      ),
    ),
  );
}

/// 一排同样宽的按钮，最多三个一行。有一个放不下时减少每行的个数。
class ActionButtons extends StatelessWidget {
  const ActionButtons(this.buttons, {super.key});

  final List<ActionButton> buttons;

  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final widest = buttons.map((button) => button.widthIn(context)).fold(0.0, max);
      final fits = ((constraints.maxWidth + _gap) / (widest + _gap)).floor();
      // 四个排成两行两个。
      final columns = min(max(1, fits), buttons.length == 4 ? 2 : 3);
      return Column(
        spacing: _gap,
        children: [
          for (var i = 0; i < buttons.length; i += columns)
            Row(
              spacing: _gap,
              children: [for (final button in buttons.skip(i).take(columns)) Expanded(child: button)],
            ),
        ],
      );
    },
  );
}

/// 卡片里的按钮，大小方便拇指点。停稳了才能点，见 [Steady]。
class ActionButton extends StatelessWidget {
  const ActionButton(this.label, {super.key, required this.onPressed, this.primary = false, this.color});

  final String label;
  final VoidCallback? onPressed;
  final bool primary;

  /// 不是 [primary] 或不能点时的底色，放在灰底上时要换。
  final Color? color;

  static const _padding = 10.0;

  static TextStyle _style(BuildContext context) =>
      context.sizes.ui(context.colors.textPrimary, weight: FontWeight.w600);

  /// 文字排成一行要多宽。
  double widthIn(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: _style(context)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width.ceilToDouble() + _padding * 2;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Steady(
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(44),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: _padding, vertical: 8),
          backgroundColor: primary ? null : color ?? colors.field,
          disabledBackgroundColor: color,
          foregroundColor: primary ? null : colors.textPrimary,
        ),
        child: Text(label, textAlign: TextAlign.center),
      ),
    );
  }
}
