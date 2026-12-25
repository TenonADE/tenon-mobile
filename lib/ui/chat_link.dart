import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/timeline.dart';
import 'delegation_brief.dart';
import 'request_rows.dart';
import 'session_page.dart';
import 'theme.dart';

/// 回复里指向其他对话的链接，写作 `tenon://delegation/<ID>` 或 `tenon://session/<ID>`，ID 可能编码过。
class ChatLinkSyntax extends md.LinkSyntax {
  static const tag = 'chat-link';
  static final _link = RegExp(r"^tenon://(delegation|session)/((?:[\w:.~!'()*-]|%[2-7][0-9A-Fa-f])+)$");

  @override
  md.Node createNode(String destination, String? title, {required List<md.Node> Function() getChildren}) {
    final match = _link.firstMatch(destination);
    if (match == null) return super.createNode(destination, title, getChildren: getChildren);
    return md.Element(tag, getChildren())..attributes.addAll({'kind': match[1]!, 'id': Uri.decodeComponent(match[2]!)});
  }
}

class ChatLinkBuilder extends MarkdownElementBuilder {
  @override
  Widget visitElementAfterWithContext(_, md.Element element, _, TextStyle? parentStyle) => Text.rich(
    WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      style: parentStyle,
      // 外层的文字会连同它一起放大。
      child: MediaQuery.withNoTextScaling(
        child: _ChatLink(
          element.textContent,
          id: element.attributes['id']!,
          isDelegation: element.attributes['kind'] == 'delegation',
          style: parentStyle,
        ),
      ),
    ),
  );
}

/// 行内小标签：标题和状态，点击打开。找不到对应的对话时只显示标题。
class _ChatLink extends StatelessWidget {
  const _ChatLink(this.title, {required this.id, required this.isDelegation, required this.style});

  final String title;
  final String id;
  final bool isDelegation;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final SessionScope(:computer, :conversation) = SessionScope.of(context);
    final live = RequestScope.of(context).live;
    return ListenableBuilder(
      listenable: Listenable.merge([conversation, computer, ...computer.all()]),
      builder: (context, _) {
        if (!isDelegation) {
          return switch (computer.find(id)) {
            null => Text(title, style: style),
            final chat => _tag(context, _ofSession(chat.computer, chat.session), chat),
          };
        }
        final timeline = conversation.timeline;
        final entry = switch (timeline?.delegation(id)) {
          null => null,
          final item => timeline!.entry(item.id),
        };
        if (entry == null) return Text(title, style: style);
        return ListenableBuilder(
          listenable: entry,
          builder: (context, _) {
            final item = entry.value as DelegationItem;
            return _tag(context, _ofDelegation(item, live: live), childOf(computer, item.delegation));
          },
        );
      },
    );
  }

  static String _ofDelegation(DelegationItem item, {required bool live}) {
    final state = item.delegation.state;
    if ((item.pending?.isNotEmpty ?? false) || state == DelegationState.awaitingInput || isWaiting(item)) {
      return 'waiting';
    }
    return switch (state) {
      DelegationState.completed => 'done',
      DelegationState.failed => 'error',
      DelegationState.cancelled || DelegationState.unknown => state.value,
      _ => live ? 'running' : 'stale',
    };
  }

  /// 还没开始过的没有状态。
  static String? _ofSession(Computer computer, Session session) {
    if (computer.waitingIn(session.id)) return 'waiting';
    final status = computer.activityOf(session.id)?.status;
    final background = session.background ?? false;
    if (status == ExecutionStatus.running || background) {
      if (computer.status != ConnectionStatus.open) return 'stale';
      return status == ExecutionStatus.running ? 'running' : 'background';
    }
    return switch (status) {
      ExecutionStatus.completed => 'done',
      ExecutionStatus.failed => 'error',
      ExecutionStatus.cancelled => 'cancelled',
      _ => null,
    };
  }

  /// [chat] 为 null 时还没有可以打开的对话。
  Widget _tag(BuildContext context, String? status, ({Computer computer, Session session})? chat) {
    final colors = context.colors;
    return GestureDetector(
      onTap: chat == null ? null : () => SessionPage.open(context, chat.computer, chat.session, title: title),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(color: colors.field, borderRadius: TenonRadius.full),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          spacing: 6,
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: chat == null ? style : style?.copyWith(color: colors.link),
              ),
            ),
            if (status != null)
              Text(
                Strings.of(context).chatLinkStatus(status),
                style: context.sizes.meta(switch (status) {
                  'waiting' => colors.waiting,
                  'error' => colors.error,
                  'done' => colors.success,
                  _ => colors.textSecondary,
                }),
              ),
          ],
        ),
      ),
    );
  }
}
