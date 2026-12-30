import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/timeline.dart';
import 'delegation_brief.dart';
import 'request_rows.dart';
import 'session_page.dart';
import 'theme.dart';

/// 在句中保留原来的可点文字和格式，单独展示时直接显示图片。
class ImageLink extends md.Element {
  ImageLink(this.link) : super.empty('img', {'src': link.attributes['href']!, 'alt': link.textContent});
  final md.Element link;
}

/// 回复里指向其他对话的链接，写作 `tenon://delegation/<ID>` 或 `tenon://session/<ID>`，ID 可能编码过。
class ChatLinkSyntax extends md.LinkSyntax {
  ChatLinkSyntax({this.imageLink});

  final bool Function(Uri uri)? imageLink;
  static const tag = 'chat-link';
  static final _link = RegExp(r"^tenon://(delegation|session)/((?:[\w:.~!'()*-]|%[0-9A-Fa-f]{2})+)$");

  @override
  md.Node createNode(String destination, String? title, {required List<md.Node> Function() getChildren}) {
    // 这里得到的地址已经编码过，没编码的中文 ID 也一样。
    final link = super.createNode(destination, title, getChildren: getChildren) as md.Element;
    final href = link.attributes['href']!;
    if (imageLink != null && imageLink!(Uri.tryParse(href) ?? Uri())) {
      final nested = link.children?.whereType<md.Element>().where((e) => e.tag == 'img').firstOrNull;
      if (nested == null) return ImageLink(link);
      return md.Element.empty('img', {'src': href, 'alt': nested.attributes['alt'] ?? link.textContent});
    }
    final match = _link.firstMatch(href);
    if (match == null) return link;
    try {
      final id = Uri.decodeComponent(match[2]!);
      return md.Element(tag, link.children)..attributes.addAll({'kind': match[1]!, 'id': id});
    } on FormatException {
      return link;
    }
  }
}

class ChatLinkBuilder extends MarkdownElementBuilder {
  ChatLinkBuilder({required this.foreign});

  /// 其他对话写的原文。派出的任务的 ID 只在写它的对话里有意义，在这里可能指到别的任务，只显示文字。
  final bool foreign;

  @override
  Widget? visitElementAfterWithContext(_, md.Element element, _, TextStyle? parentStyle) {
    final isDelegation = element.attributes['kind'] == 'delegation';
    if (foreign && isDelegation) return null;
    return Text.rich(
      WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        style: parentStyle,
        // 外层的文字会连同它一起放大。
        child: MediaQuery.withNoTextScaling(
          child: _ChatLink(
            element.textContent,
            id: element.attributes['id']!,
            isDelegation: isDelegation,
            style: parentStyle,
          ),
        ),
      ),
    );
  }
}

/// 标签只有一行字高。点在它附近也算点中，不用撑开行距。
class ChatLinkTaps extends SingleChildRenderObjectWidget {
  const ChatLinkTaps({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTaps();
}

class _RenderTaps extends RenderProxyBox {
  static const _minSize = 44.0;

  /// 父级不检查范围，所以点在边上一点、超出自己的大小时也会来问。
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      super.hitTest(result, position: _hitsLink(position) ? position : _nearestTag(position) ?? position);

  /// 正好点在标签或普通链接上。
  bool _hitsLink(Offset position) {
    final hit = BoxHitTestResult();
    super.hitTest(hit, position: position);
    return hit.path.any(
      (entry) => switch (entry.target) {
        final TextSpan span => span.recognizer != null,
        final target => _isTag(target),
      },
    );
  }

  static bool _isTag(Object target) => target is RenderMetaData && target.metaData == ChatLinkTaps;

  /// 扩大后包含 [position] 的标签里最近的一个，返回它的中心。
  Offset? _nearestTag(Offset position) {
    Offset? nearest;
    var distance = double.infinity;
    void visit(RenderObject object) {
      if (_isTag(object)) {
        final rect = MatrixUtils.transformRect(object.getTransformTo(this), Offset.zero & (object as RenderBox).size);
        final Offset(:dx, :dy) = position - rect.center;
        final (x, y) = (max(0.0, dx.abs() - rect.width / 2), max(0.0, dy.abs() - rect.height / 2));
        final near = dx.abs() < max(_minSize, rect.width) / 2 && dy.abs() < max(_minSize, rect.height) / 2;
        if (near && x + y < distance) (nearest, distance) = (rect.center, x + y);
      }
      object.visitChildren(visit);
    }

    visitChildren(visit);
    return nearest;
  }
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
    final DelegationItem(:pending, delegation: Delegation(:state)) = item;
    final waiting = (pending?.isNotEmpty ?? false) || state == DelegationState.awaitingInput || isWaiting(item);
    return switch (state) {
      DelegationState.completed when !waiting => 'done',
      DelegationState.failed when !waiting => 'error',
      DelegationState.cancelled || DelegationState.unknown when !waiting => state.value,
      _ when !live => 'stale',
      _ => waiting ? 'waiting' : 'running',
    };
  }

  /// 还没开始过的没有状态。
  static String? _ofSession(Computer computer, Session session) {
    final waiting = computer.waitingIn(session.id);
    final status = computer.activityOf(session.id)?.status;
    if (waiting || status == ExecutionStatus.running || (session.background ?? false)) {
      if (!computer.showRunning) return 'stale';
      if (waiting) return 'waiting';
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
    final tag = GestureDetector(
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
    return chat == null ? tag : MetaData(metaData: ChatLinkTaps, child: tag);
  }
}
