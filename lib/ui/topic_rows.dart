import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/reply.dart';
import '../state/timeline.dart';
import '../state/topics.dart';
import 'brief.dart';
import 'choose.dart';
import 'request_rows.dart';
import 'session_page.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// 话题交回主对话的一次结论。主对话里是一张独立的卡片，话题里嵌在那一轮中。点开头去另一边的对话。
///
/// 被新的一次取代后只留开头，点开再看内容。
class TopicResult extends StatelessWidget {
  const TopicResult(this.item, this.timeline, {super.key});

  final TopicResultItem item;
  final Timeline timeline;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final SessionScope(:computer, :session) = SessionScope.of(context);
    final TopicResultItem(:id, :topicSessionId, :mainSessionId, :revision, :conclusion, :openIssues) = item;
    final inTopic = session.id == topicSessionId;
    final latest = timeline.latestRevision(topicSessionId);
    final outdated = revision < latest;
    final open = !outdated || (context.findAncestorStateOfType<TimelineViewState>()?.isOpen(id) ?? false);
    return ListenableBuilder(
      listenable: computer,
      builder: (context, _) {
        final other = computer.find(inTopic ? mainSessionId : topicSessionId);
        final title = other?.session.title ?? '';
        final children = [
          BriefHead(
            inTopic ? PhosphorIcons.check : PhosphorIcons.chatText,
            inTopic
                ? strings.topicHanded
                : title.isEmpty
                ? strings.topic
                : title,
            muted: outdated,
            notes: [
              if (latest > 1)
                TextSpan(text: strings.topicTimes(revision))
              else if (!inTopic)
                TextSpan(text: strings.topicConclusion),
              if (outdated)
                TextSpan(text: strings.topicOutdated)
              else if (!inTopic)
                item.deliveredToTurnId != null
                    ? TextSpan(text: strings.topicDelivered)
                    : TextSpan(
                        text: strings.topicUndelivered,
                        style: TextStyle(color: colors.link, fontWeight: FontWeight.w600),
                      ),
            ],
            onTap: other == null ? null : () => SessionPage.open(context, other.computer, other.session),
          ),
          if (open) ...[LongText('$id/text', conclusion), if (openIssues?.isNotEmpty ?? false) OpenIssues(openIssues!)],
          if (outdated)
            Align(
              alignment: Alignment.centerLeft,
              child: FoldButton(id, open: strings.showLess, closed: strings.topicShowOld),
            ),
        ];
        return inTopic
            ? BriefBox(children: children)
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: children);
      },
    );
  }
}

/// Domo 提议的几个话题，各自选 Agent 和模型后开始。
class TopicProposal extends StatelessWidget {
  const TopicProposal(this.item, {super.key});

  final TopicProposalItem item;

  @override
  Widget build(BuildContext context) {
    final SessionScope(:computer, :session) = SessionScope.of(context);
    final RequestScope(:conversation, :online) = RequestScope.of(context);
    final waiting = [
      for (final topic in item.topics)
        if (topic.topicSessionId == null) topic,
    ];
    Reply replyOf(ProposedTopic topic) => conversation.replyTo('${item.id}/${topic.id}');
    // 开始时的那一份已经处理完，重发另用一份。
    Reply resendOf(ProposedTopic topic) => conversation.replyTo('${item.id}/${topic.id}/resend');
    void resend(ProposedTopic topic) => resendOf(topic).submit(
      OpenTopic(
        sessionId: session.id,
        proposal: TopicProposalRef(itemId: item.id, topicId: topic.id, retryFirstMessage: true),
      ),
    );
    void start(ProposedTopic topic) {
      final reply = replyOf(topic);
      reply.submit(
        OpenTopic(
          sessionId: session.id,
          proposal: TopicProposalRef(itemId: item.id, topicId: topic.id),
          runtimeId: reply.assistant?.runtimeId,
          config: reply.assistant?.config,
        ),
      );
    }

    // 旧版电脑不能开话题，只列出提议。
    final supported = computer.client.supports((features) => features.topics);
    return ListenableBuilder(
      listenable: Listenable.merge([
        computer,
        computer.newTask,
        for (final topic in item.topics) ...[replyOf(topic), resendOf(topic)],
      ]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          for (final topic in item.topics)
            BriefBox(
              children: [
                _head(context, computer, topic),
                if (topic.topicSessionId == null && supported)
                  ..._controls(context, replyOf(topic), () => start(topic)),
                if (topic.firstMessageStatus case final status?)
                  ..._firstMessage(context, status, resendOf(topic), () => resend(topic)),
              ],
            ),
          if (waiting.length > 1 && supported)
            ActionButton(
              Strings.of(context).topicStartAll,
              primary: true,
              onPressed: online && waiting.any((topic) => !replyOf(topic).busy) ? () => waiting.forEach(start) : null,
            ),
        ],
      ),
    );
  }

  Widget _head(BuildContext context, Computer computer, ProposedTopic topic) {
    final strings = Strings.of(context);
    final ProposedTopic(:title, :toDecide, :topicSessionId, :firstMessageStatus) = topic;
    final started = topicSessionId == null ? null : computer.find(topicSessionId);
    return BriefHead(
      PhosphorIcons.chatText,
      title,
      notes: [
        if (topicSessionId != null && firstMessageStatus == null)
          TextSpan(
            text: strings.topicStarted,
            style: TextStyle(color: context.colors.link, fontWeight: FontWeight.w600),
          ),
        TextSpan(text: strings.topicToDecide(toDecide)),
      ],
      onTap: started == null ? null : () => SessionPage.open(context, started.computer, started.session, title: title),
    );
  }

  /// 话题建好了，但第一句没发出去，或还不知道送到没有。只有没发出去的能重发。
  List<Widget> _firstMessage(
    BuildContext context,
    ProposedTopicFirstMessageStatus status,
    Reply reply,
    VoidCallback resend,
  ) {
    final strings = Strings.of(context);
    final colors = context.colors;
    if (status == ProposedTopicFirstMessageStatus.unconfirmed) {
      return [Text(strings.topicFirstUnconfirmed, style: context.sizes.meta(colors.textSecondary))];
    }
    return [
      Semantics(
        liveRegion: true,
        child: Text(
          [strings.topicFirstFailed, if (reply.failure case final failure?) '$failure'].join('\n'),
          style: context.sizes.meta(colors.error),
        ),
      ),
      ActionButton(
        reply.interrupted
            ? strings.topicStartUnconfirmed
            : reply.busy
            ? strings.topicResending
            : strings.topicResend,
        color: colors.raised,
        onPressed: RequestScope.of(context).online && !reply.busy ? resend : null,
      ),
    ];
  }

  List<Widget> _controls(BuildContext context, Reply reply, VoidCallback start) {
    final strings = Strings.of(context);
    final SessionScope(:computer, :session) = SessionScope.of(context);
    final online = RequestScope.of(context).online;
    final main = computer.find(session.id)?.session ?? session;
    final runtimes = computer.newTask.runtimes ?? computer.runtimes;
    Runtime? find(String id) => runtimes.where((runtime) => runtime.id == id).firstOrNull;
    // 主对话在另一台电脑上执行时，不知道它用的 Agent 有哪些模型。
    final mainRuntime = main.remote == null ? find(main.runtimeId) : null;
    final picked = reply.assistant;
    final runtime = picked == null ? mainRuntime : find(picked.runtimeId);
    final config = picked?.config ?? main.config;
    final limit = main.config.permissionMode ?? mainRuntime?.capabilities.defaultPermissionMode;
    void pick(String runtimeId, SessionConfig config) =>
        reply.update(() => reply.assistant = (runtimeId: runtimeId, config: config));
    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _Picker(
            runtime == null ? strings.topicSameAssistant : capitalize(runtime.harness),
            onTap: !online || reply.busy
                ? null
                : () {
                    // 可能刚在电脑上装好或登录。
                    computer.newTask.load(recheck: true);
                    choose(
                      context,
                      strings.assistant,
                      () => [
                        for (final item in computer.newTask.runtimes ?? computer.runtimes)
                          _option(strings, item, item.id == (picked?.runtimeId ?? mainRuntime?.id), () {
                            item.id == mainRuntime?.id
                                ? reply.update(() => reply.assistant = null)
                                : pick(item.id, topicConfig(item, limit)!);
                          }, allowed: item.id == mainRuntime?.id || topicConfig(item, limit) != null),
                      ],
                      listenable: Listenable.merge([computer, computer.newTask]),
                    );
                  },
          ),
          if (runtime != null)
            _Picker(
              modelOf(runtime, config.modelId) ?? defaultModel(strings, runtime),
              onTap: !online || reply.busy
                  ? null
                  : () => choose(
                      context,
                      strings.model,
                      () => [
                        for (final id in [null, for (final model in runtime.models) model.id])
                          (
                            title: id == null ? defaultModel(strings, runtime) : modelOf(runtime, id)!,
                            detail: null,
                            selected: id == config.modelId,
                            danger: false,
                            onTap: () => pick(
                              runtime.id,
                              SessionConfig(
                                modelId: id,
                                permissionMode: config.permissionMode,
                                planMode: config.planMode,
                              ),
                            ),
                          ),
                      ],
                      listenable: computer,
                    ),
            ),
        ],
      ),
      if (reply.failure case final failure?)
        Semantics(
          liveRegion: true,
          child: Text(strings.topicStartFailed('$failure'), style: context.sizes.meta(context.colors.error)),
        ),
      ActionButton(
        reply.interrupted
            ? strings.topicStartUnconfirmed
            : reply.busy
            ? strings.topicStarting
            : strings.topicStart,
        color: context.colors.raised,
        onPressed: online && !reply.busy ? start : null,
      ),
    ];
  }

  /// 权限高于主对话的 Agent 不能选。
  static Option _option(Strings strings, Runtime runtime, bool selected, VoidCallback onTap, {required bool allowed}) {
    final option = runtimeOption(strings, runtime, selected: selected, onTap: onTap);
    if (allowed || option.onTap == null) return option;
    return (title: option.title, detail: strings.topicPermission, selected: selected, danger: false, onTap: null);
  }
}

/// 一项选择的当前值，点开换。
class _Picker extends StatelessWidget {
  const _Picker(this.value, {required this.onTap});

  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Material(
      color: colors.raised,
      borderRadius: TenonRadius.full,
      child: InkWell(
        borderRadius: TenonRadius.full,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.sizes.ui(onTap == null ? colors.textTertiary : colors.textBody),
                ),
              ),
              Icon(PhosphorIcons.caretDown, size: 14, color: colors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
