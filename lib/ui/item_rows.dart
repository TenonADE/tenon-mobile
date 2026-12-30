import 'dart:ui' show lerpDouble;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/message_input.dart';
import '../state/timeline.dart';
import '../state/usage.dart';
import 'app_shell.dart';
import 'artifacts_page.dart';
import 'brief.dart';
import 'card.dart';
import 'changes_card.dart';
import 'choose.dart';
import 'delegation_brief.dart';
import 'feedback_page.dart';
import 'fold.dart';
import 'found_mark.dart';
import 'handoff_entries.dart';
import 'harness_mark.dart';
import 'line_icon.dart';
import 'markdown.dart';
import 'mention_field.dart';
import 'message_attachments.dart';
import 'plan_steps.dart';
import 'question_batch_card.dart';
import 'question_card.dart';
import 'reply_card.dart';
import 'request_rows.dart';
import 'run_mark.dart';
import 'runtime_info.dart';
import 'session_links.dart';
import 'session_page.dart';
import 'step_rows.dart';
import 'theme.dart';
import 'timeline_view.dart';
import 'tokens.gen.dart';
import 'topic_rows.dart';
import 'workbench_page.dart';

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
      UserMessageItem() =>
        timeline.isIncoming(item)
            ? _Incoming(item, timeline)
            : FoundMark.wrap(context, item, _UserMessage(item, timeline)),
      AgentMessageItem() =>
        row.entries.length == 1
            ? FoundMark.wrap(context, item, _reply(context, item))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  for (final entry in row.entries)
                    FoundMark.wrap(
                      context,
                      entry.value,
                      _reply(context, entry.value as AgentMessageItem, key: ValueKey(entry)),
                    ),
                ],
              ),
      ArtifactItem() => _artifact(context, item),
      TodosCreatedItem() => InfoLine(
        LineIcons.listChecks,
        strings.todoCreated,
        detail: item.todos.map((t) => t.title).join(strings.listSeparator),
      ),
      TodoCompletedItem() => InfoLine(LineIcons.checkCircle, strings.todoCompleted, detail: item.todo.title),
      NoteSavedItem() => InkWell(
        onTap: () =>
            openNote(context, AppShell.of(context).widget.computers, SessionScope.of(context).computer, item.noteId),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: InfoLine(LineIcons.article, strings.noteSaved, detail: item.title, color: colors.link),
        ),
      ),
      PlanItem() => FoundMark.wrap(context, item, _Plan(item, timeline)),
      ErrorItem(:final message) => _ErrorCard(message, errorCode: 'session_error'),
      NoticeItem(:final text) => InfoLine(LineIcons.info, text, maxLines: null),
      ApprovalItem() => ApprovalCard(
        item,
        tool: timeline.item(item.parentItemId),
        incomplete: timeline.incomplete(item),
      ),
      QuestionItem() => QuestionCard(item),
      QuestionBatchItem() => FoundMark.wrap(context, item, QuestionBatchCard(item)),
      SubagentItem() => _Subagent(item),
      DelegationItem() =>
        isWaiting(item) ? DelegationCard(item, incomplete: timeline.incomplete(item)) : DelegationBrief(item),
      HandoffItem() || ContextRefreshItem() => ContextCard(item),
      HandoffToItem(:final toSessionId) => HandoffLink(toSessionId),
      CompactionItem(:final status) => InfoLine(LineIcons.arrowsInSimple, strings.compaction(status.value)),
      PluginActivityItem(:final pluginId, :final phase, :final status) => InfoLine(
        LineIcons.puzzlePiece,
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

  Widget _artifact(BuildContext context, ArtifactItem item) {
    final computer = SessionScope.maybeOf(context)?.computer;
    final s = Strings.of(context);
    if (computer == null) return InfoLine(LineIcons.cube, item.title, detail: s.artifactOffline);
    return ListenableBuilder(
      listenable: computer,
      builder: (_, _) => ArtifactRow(
        computer,
        id: item.artifactId,
        title: item.title,
        entry: item.entry,
        version: item.version,
        kind: item.kind,
        detail: item.action == ArtifactItemAction.created ? s.artifactCreated : s.artifactUpdated,
      ),
    );
  }

  static Widget _reply(BuildContext context, AgentMessageItem item, {Key? key}) => MarkdownText(
    item.text,
    key: key,
    id: item.id,
    live: context.findAncestorStateOfType<TimelineViewState>()?.isLive(item.turnId) ?? false,
    images: true,
  );
}

String firstLine(String text) => text.trim().split('\n').first;

Future<void> copyText(BuildContext context, String text) async {
  final strings = Strings.of(context);
  final messenger = ScaffoldMessenger.of(context);
  var message = strings.copied;
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } on PlatformException {
    message = strings.copyFailed;
  }
  if (context.mounted) messenger.showSnackBar(SnackBar(content: Text(message)));
}

/// 次要条目的一行说明，下面可选一段弱化的正文。
class InfoLine extends StatelessWidget {
  const InfoLine(this.icon, this.text, {super.key, this.detail, this.color, this.maxLines = 2});

  final LineIconData icon;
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
          padding: const EdgeInsets.only(top: 1),
          child: LineIcon(icon, size: 17, color: color ?? colors.textTertiary),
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

String subagentTitle(Strings strings, SubagentItem item) {
  final SubagentItem(:status, :task, :reason) = item;
  final result = status == ItemStatus.completed
      ? firstLine(item.result ?? '').replaceAll(RegExp(r'^[#*\s]+|\*+$'), '')
      : '';
  final summary = [
    if (item.taskPending != true) firstLine(task),
    result,
    firstLine(reason ?? ''),
  ].where((s) => s.isNotEmpty).firstOrNull;
  return item.agentName ?? summary ?? strings.subagentName;
}

/// 点开原生子 Agent 的只读执行详情，也能在里面处理审批和提问。
class _Subagent extends StatelessWidget {
  const _Subagent(this.item);

  final SubagentItem item;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final SubagentItem(:childSessionId, :status) = item;
    final title = subagentTitle(strings, item);
    final computer = SessionScope.of(context).computer;
    final running = status == ItemStatus.running || status == ItemStatus.pending;
    final live = RequestScope.of(context).live;
    final start = item.startedAt;
    final ticking = running && live && start != null;
    return StreamBuilder<void>(
      stream: ticking ? Stream<void>.periodic(const Duration(seconds: 1)) : null,
      builder: (context, _) {
        final end = ticking ? DateTime.now().millisecondsSinceEpoch : item.endedAt;
        final ms = item.durationMs ?? (start != null && end != null ? end - start : null);
        final stats = [
          if (item.toolCount case final count?) strings.childTools(count),
          if (ms != null && ms >= 0) durationText(strings, Duration(milliseconds: ms)),
        ].join(' · ');
        return ListenableBuilder(
          listenable: computer,
          builder: (context, _) {
            final waiting = computer.waitingIn(childSessionId);
            // 刚创建时列表可能还没更新。
            final child = computer.sessions?.where((session) => session.id == childSessionId).firstOrNull;
            final done = status == ItemStatus.completed && !waiting;
            final inlineStats = MediaQuery.sizeOf(context).width >= 600 && stats.isNotEmpty;
            final notes = [if (!inlineStats && stats.isNotEmpty) stats, if (running && !live) strings.lastSynced];
            return ReplyBlock(
              child: InkWell(
                borderRadius: TenonRadius.md,
                onTap: child == null ? null : () => SessionPage.open(context, computer, child, title: title),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    spacing: 8,
                    children: [
                      HarnessMark(SessionScope.of(context).harness, size: context.sizes.icon),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          spacing: 2,
                          children: [
                            Text(
                              done || (running && !waiting && item.agentName != null)
                                  ? title
                                  : strings.subagent(
                                      waiting ? strings.statusWaiting : strings.itemStatus(status.value),
                                      title,
                                    ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.sizes.ui(
                                waiting ? context.colors.waiting : context.colors.textPrimary,
                                weight: FontWeight.w600,
                              ),
                            ),
                            for (final note in notes)
                              Text(
                                note,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.sizes.meta(context.colors.textSecondary),
                              ),
                          ],
                        ),
                      ),
                      if (inlineStats)
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.36),
                          child: Text(
                            stats,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: context.sizes.meta(context.colors.textSecondary),
                          ),
                        ),
                      if (running && live && !waiting) const Spinner(),
                      if (done)
                        LineIcon(
                          LineIcons.check,
                          size: 18,
                          color: context.colors.success,
                          semanticLabel: strings.itemStatus(status.value),
                        ),
                      if (child != null) LineIcon(LineIcons.caretRight, size: 16, color: context.colors.textTertiary),
                    ],
                  ),
                ),
              ),
            );
          },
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
      listenable: Listenable.merge([computer, ...computer.all()]),
      builder: (context, _) {
        final UserMessageItem(:origin, :replyFrom) = item;
        final plugin = origin == null && replyFrom == null ? timeline.wakeOf(item) : origin?.pluginId;
        if (plugin != null) {
          return _card(context, LineIcons.puzzlePiece, switch (_pluginName(context, plugin)) {
            null => strings.fromPluginUnknown,
            final name => origin == null ? strings.pluginWake(name) : strings.fromPlugin(name),
          });
        }
        final task = timeline.delegation(origin?.delegationId ?? '');
        final assigner = timeline.assignerOf(item);
        final id = origin?.sessionId ?? replyFrom ?? task?.delegation.childSessionId ?? assigner?.sessionId ?? '';
        final peerId = assigner?.sessionId == id ? assigner?.peerId : null;
        final remote = peerId != null || (origin?.remote ?? false);
        // 其他电脑上的只认公钥对应的那台，免得写错来源。
        final source = peerId == null ? null : computer.peer(peerId);
        final from = remote && source == null ? null : computer.find(id, on: source);
        final name = from?.session.title ?? '';
        final open = from == null ? null : () => SessionPage.open(context, from.computer, from.session);
        if (origin?.kind == UserMessageItemOriginKind.delegation) {
          final text = task == null ? strings.fromTaskUnknown : strings.fromTask(firstLine(task.task));
          // 原文是写给 Agent 的审批说明，带着各种 ID，不显示。
          return _card(context, LineIcons.paperPlaneTilt, text, body: false, onTap: open);
        }
        return _card(
          context,
          LineIcons.chatText,
          source != null
              ? name.isEmpty
                    ? strings.fromComputer(source.host.name)
                    : strings.fromChatOn(source.host.name, name)
              : name.isNotEmpty
              ? strings.fromChat(name)
              : remote
              ? strings.fromChatElsewhere
              : strings.fromChatUnknown,
          onTap: open,
        );
      },
    );
  }

  Widget _card(BuildContext context, LineIconData icon, String source, {bool body = true, VoidCallback? onTap}) {
    final text = spokenText(item);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        if (onTap == null)
          InfoLine(icon, source)
        else
          Semantics(
            button: true,
            child: InkWell(
              borderRadius: TenonRadius.md,
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(child: InfoLine(icon, source)),
                    LineIcon(LineIcons.caretRight, size: 16, color: context.colors.textTertiary),
                  ],
                ),
              ),
            ),
          ),
        if (item.attachments case final files? when files.isNotEmpty) MessageAttachments(files),
        if (body && text.isNotEmpty) LongText('${item.id}/text', text),
      ],
    );
  }
}

class _UserMessage extends StatelessWidget {
  const _UserMessage(this.item, this.timeline);

  final UserMessageItem item;
  final Timeline timeline;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final references =
        (item.references?.length ?? 0) +
        (item.remoteReferences?.length ?? 0) +
        (item.resourceReferences?.where((r) => r.pluginId == 'workbench' && r.kind == 'artifact').length ?? 0);
    final host = SessionScope.maybeOf(context)?.computer;
    final notes = [
      if (references > 0 && host == null) strings.references(references),
      // 基础中继不传附件，只有附件的消息由电脑换成这个占位符。
      if (item.text == '[附件]' && RequestScope.of(context).conversation.ordinary) strings.attachmentRelay,
    ];
    return Bubble(
      spokenText(item),
      id: '${item.id}/text',
      partners: item.partners ?? const [],
      links: references > 0 && host != null ? SessionLinks(host, item) : null,
      notes: notes,
      attachments: item.attachments ?? const [],
      canCopy: !timeline.incomplete(item),
      time: messageTime(timeline.sentAt(item)),
    );
  }
}

String? messageTime(int? at) {
  if (at == null) return null;
  final time = DateTime.fromMillisecondsSinceEpoch(at);
  final minutes = '${'${time.hour}'.padLeft(2, '0')}:${'${time.minute}'.padLeft(2, '0')}';
  return DateUtils.isSameDay(time, DateTime.now()) ? minutes : '${time.month}/${time.day} $minutes';
}

/// 靠右的我的消息，右下收成小角。[partners] 是其中 @ 的搭档，[notes] 是写在前面的说明。
class Bubble extends StatelessWidget {
  const Bubble(
    this.text, {
    super.key,
    this.id,
    this.partners = const [],
    this.links,
    this.notes = const [],
    this.attachments = const [],
    this.time,
    this.canCopy = true,
  });

  final String text;
  final String? id;
  final List<PartnerRef> partners;
  final Widget? links;
  final List<String> notes;
  final List<Attachment> attachments;
  final String? time;
  final bool canCopy;

  static final _radius = TenonRadius.lg.copyWith(bottomRight: const Radius.circular(RadiusTokens.radiusSm));

  // 以 Agent 卡片可用的宽度为准。平板分屏时在两种布局之间连续过渡。
  static double _leftInset(double width) {
    const compact = 600.0;
    const wide = 840.0;
    const inset = SpaceTokens.space32 * 2;
    if (width <= compact) return inset;
    if (width >= wide) return width * 0.3;
    return lerpDouble(inset, wide * 0.3, (width - compact) / (wide - compact))!;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return LayoutBuilder(
      builder: (context, bounds) => Padding(
        padding: EdgeInsets.only(left: _leftInset(bounds.maxWidth)),
        child: MessageWithFooter(
          mine: true,
          text: canCopy ? text : null,
          time: time,
          overlap: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: SpaceTokens.space8,
            children: [
              if (attachments.isNotEmpty) MessageAttachments(attachments, mine: true),
              if (text.isNotEmpty || notes.isNotEmpty || links != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: CustomPaint(
                    painter: CardPainter(colors, radius: _radius, mine: true),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          ?links,
                          for (final note in notes) Text(note, style: context.sizes.meta(colors.mineSecondary)),
                          if (text.isNotEmpty)
                            LongText(
                              id,
                              text,
                              span: TextSpan(children: markMentions(text, partners, mentionStyle(colors.mineLink))),
                              tags: partners.isEmpty
                                  ? null
                                  : Text(
                                      partners.map((partner) => '@${partner.name}').join(' '),
                                      style: context.sizes.meta(colors.mineLink, weight: FontWeight.w600),
                                    ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String durationText(Strings strings, Duration elapsed) => elapsed.inMinutes == 0
    ? strings.childSeconds(elapsed.inSeconds)
    : strings.childMinutes(elapsed.inMinutes, (elapsed.inSeconds % 60).toString().padLeft(2, '0'));

String elapsedText(Strings strings, Duration elapsed) =>
    elapsed.inHours == 0 ? durationText(strings, elapsed) : strings.turnHours(elapsed.inHours, elapsed.inMinutes % 60);

String? turnCost(BuildContext context, Timeline timeline, String id) {
  final usd = timeline.costOf(id);
  if (usd == null) return null;
  final strings = Strings.of(context);
  final label = switch (context.findAncestorWidgetOfExactType<SessionScope>()?.harness) {
    'pi' => strings.turnRunTotal,
    _ when timeline.refreshed => strings.turnAfterRefresh,
    'claude' when timeline.before == null => strings.turnSessionTotal,
    _ => strings.turnTotal,
  };
  return '$label ${formatCost(usd)}';
}

/// 卡片外的操作行。图标留在卡片下方，透明点击区可向上借用卡片底部的留白。
class MessageWithFooter extends StatelessWidget {
  const MessageWithFooter({
    super.key,
    required this.child,
    required this.overlap,
    this.reply = false,
    this.mine = false,
    this.branch,
    this.text,
    this.time,
    this.elapsed,
    this.cost,
  });

  final Widget child;
  final double overlap;
  final bool reply;
  final bool mine;
  final Widget? branch;
  final String? text;
  final String? time;
  final Duration? elapsed;
  final String? cost;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final copy = text?.isNotEmpty ?? false;
    if (!copy && branch == null && time == null && elapsed == null && cost == null) return child;
    final flat = reply && !colors.replyCards;
    final overlap = flat ? 0.0 : this.overlap;
    final branchSize = flat ? 44.0 : context.sizes.button;
    final height = copy || branch != null ? 44 - overlap : 28.0;
    // 44 的按钮里，复制图形左边有 15 的空白。只移动绘制位置，点击区仍完整留在列表内。
    Widget alignAction(Widget child) => flat && (copy || branch != null)
        ? Transform.translate(offset: const Offset(-15, 0), transformHitTests: false, child: child)
        : child;
    final style = context.sizes.meta(colors.textSecondary);
    final strings = Strings.of(context);
    final label = [
      ?time,
      if (elapsed case final duration?) strings.turnElapsed(elapsedText(strings, duration)),
      ?cost,
    ].join(' · ');
    final line = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!mine && copy) const SizedBox(width: 44),
        if (branch != null) SizedBox(width: branchSize),
        if (label.isNotEmpty)
          Flexible(
            child: Text(
              label,
              style: style,
              maxLines: branch == null ? null : 1,
              overflow: branch == null ? null : TextOverflow.ellipsis,
            ),
          ),
        if (mine && copy) const SizedBox(width: 44),
      ],
    );
    return Stack(
      alignment: mine ? Alignment.bottomRight : Alignment.bottomLeft,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            child,
            Align(
              alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: height),
                child: alignAction(line),
              ),
            ),
          ],
        ),
        if (branch != null)
          Positioned(
            left: copy ? 44 : 0,
            bottom: 0,
            width: branchSize,
            height: branchSize,
            child: Padding(
              padding: EdgeInsets.only(top: overlap),
              child: alignAction(branch!),
            ),
          ),
        if (copy)
          Positioned(
            bottom: 0,
            width: 44,
            height: 44,
            child: alignAction(
              IconButton(
                tooltip: MaterialLocalizations.of(context).copyButtonLabel,
                padding: EdgeInsets.only(top: overlap),
                icon: LineIcon(LineIcons.copy, size: 18, color: colors.textSecondary),
                onPressed: () => copyText(context, text!),
              ),
            ),
          ),
      ],
    );
  }
}

class _Plan extends StatelessWidget {
  const _Plan(this.item, this.timeline);

  final PlanItem item;
  final Timeline timeline;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(strings.plan, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
        if (item.text case final text? when text.isNotEmpty) MarkdownText(text, id: item.id),
        if (item.steps.isNotEmpty) PlanSteps(item, timeline, live: RequestScope.of(context).live),
      ],
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard(this.message, {this.errorCode, this.raw, this.detailsId});

  final String? raw;
  final String? detailsId;

  final String message;
  final String? errorCode;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final canFeedback = AppShell.maybeOf(context) != null;
    final scope = SessionScope.maybeOf(context);
    return Container(
      padding: EdgeInsets.fromLTRB(12, 12, canFeedback ? 4 : 12, 12),
      decoration: BoxDecoration(color: colors.errorSurface, borderRadius: TenonRadius.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: 8,
        children: [
          LineIcon(LineIcons.warningCircle, size: 19, color: colors.error),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(message, style: context.sizes.ui(colors.textPrimary)),
                if (raw != null && detailsId != null) ...[
                  FoldRow(
                    id: detailsId,
                    title: Text(strings.turnDetails, style: context.sizes.meta(colors.textSecondary)),
                  ),
                  Fold(
                    open: context.findAncestorStateOfType<TimelineViewState>()!.isOpen(detailsId!),
                    builder: (_) => CodeBox(raw!),
                  ),
                ],
              ],
            ),
          ),
          if (canFeedback)
            TextButton(
              onPressed: () => FeedbackPage.open(
                context,
                computer: scope?.computer,
                page: 'chat',
                errorCode: errorCode,
                harness: scope?.harness,
              ),
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(strings.feedback, style: context.sizes.meta(colors.link, weight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }
}

class TurnResultRow extends StatelessWidget {
  const TurnResultRow(this.result, this.timeline, {super.key});

  final TurnResult result;
  final Timeline timeline;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final (:turnId, :diffs, :end) = result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: SpaceTokens.space8,
      children: [
        if (diffs.isNotEmpty) ChangesCard(turnId, diffs),
        if (end?.status == EndStatus.cancelled) InfoLine(LineIcons.prohibit, strings.turnCancelled),
        if (end != null && end.status == EndStatus.failed) _failure(context, strings, end),
      ],
    );
  }

  Widget _failure(BuildContext context, Strings strings, TurnOutcome end) {
    final (:turnId, :error, :reason, status: _) = end;
    final kind = error?.kind ?? TurnErrorKind.other;
    final plugin = kind == TurnErrorKind.plugin;
    var title = strings.turnError(kind.value);
    final remote = timeline.remoteOf(turnId);
    if (kind == TurnErrorKind.authenticationFailed && remote != null) {
      final host = SessionScope.maybeOf(context)?.computer.peer(remote.peerId);
      final harness = host?.harnesses[remote.runtimeId];
      title = strings.turnRemoteLogin(
        host?.host.name ?? strings.otherComputer,
        harness == null ? strings.assistant : capitalize(harness),
      );
    } else if (error?.retryAt case final at?) {
      title = strings.turnRetryAt(title, formatQuotaTime(strings, at));
    }
    return _ErrorCard(
      [title, if (plugin) strings.turnPluginNote else ?reason].join('\n'),
      errorCode: kind.value,
      raw: plugin ? reason : null,
      detailsId: 'failure:$turnId',
    );
  }
}

/// 消息流末尾：这一轮正在做什么，或者上一轮没有正常结束的原因。
class TurnStatus extends StatelessWidget {
  const TurnStatus(this.timeline, {super.key});

  final Timeline timeline;

  /// 等用户处理时由审批和提问条目说明，过程行正在动时由它说明，这里都不显示。
  static bool visible(Timeline timeline, {required bool live}) =>
      timeline.activeTurnId != null ? !live || !timeline.waiting && timeline.liveSteps == null : _interrupted(timeline);

  // 一开始就中断、还没有任何条目时，仍在消息流末尾显示原因。
  static bool _interrupted(Timeline timeline) {
    final end = timeline.lastEnd;
    return end != null &&
        end.status != EndStatus.completed &&
        !timeline.rows.any((row) => row.result?.turnId == end.turnId);
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final live = RequestScope.of(context).live;
    if (timeline.activeTurnId != null) {
      if (!live) return InfoLine(LineIcons.cloudSlash, strings.workingStale);
      final start = timeline.activeSince;
      final cost = turnCost(context, timeline, timeline.activeTurnId!);
      final line = StreamBuilder<void>(
        stream: Stream<void>.periodic(const Duration(seconds: 1)),
        builder: (context, _) {
          final item = timeline.activeItem;
          final ms = start == null ? null : DateTime.now().millisecondsSinceEpoch - start;
          final facts = [
            if (ms != null && ms >= 0) elapsedText(strings, Duration(milliseconds: ms)),
            ?cost,
          ].join(' · ');
          return Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              RunMark(runState(item)),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: activityText(strings, item),
                        style: context.sizes.steps(context.colors.textPrimary, weight: FontWeight.w600),
                      ),
                      TextSpan(text: '  $facts', style: context.sizes.meta(context.colors.textSecondary)),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      );
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: context.colors.replyCards ? 16 : 0, vertical: 8),
          child: line,
        ),
      );
    }
    return _reason(strings);
  }

  Widget _reason(Strings strings) {
    final end = timeline.lastEnd!;
    return TurnResultRow((turnId: end.turnId, diffs: const [], end: end), timeline);
  }
}

class Spinner extends StatelessWidget {
  const Spinner({super.key});

  @override
  Widget build(BuildContext context) =>
      SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: context.colors.running));
}
