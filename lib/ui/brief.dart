import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart' show TopicTask;

import '../l10n/strings.dart';
import 'edge_fade.dart';
import 'line_icon.dart';
import 'markdown.dart';
import 'reply_card.dart';
import 'selectable_body.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// 回复卡片里再套的一块。
class BriefBox extends StatelessWidget {
  const BriefBox({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ReplyBlock(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: children),
    ),
  );
}

/// 话题、派出的任务这几种卡片的开头：圆图标、标题和说明，整块点开对应的对话。
///
/// [notes] 各段之间用点隔开，点不会折到行首。[muted] 用在已经被新的一次取代的卡片上。[onTap] 为 null 时没有可以打开的。
class BriefHead extends StatelessWidget {
  const BriefHead(this.icon, this.title, {super.key, required this.notes, this.muted = false, required this.onTap});

  final LineIconData icon;
  final String title;
  final List<InlineSpan> notes;
  final bool muted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sizes = context.sizes;
    return Semantics(
      button: onTap != null,
      child: InkWell(
        borderRadius: TenonRadius.md,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            spacing: 10,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(shape: BoxShape.circle, color: muted ? colors.field : colors.tint),
                child: LineIcon(icon, size: 20, color: muted ? colors.textTertiary : colors.link),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 1,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: sizes.ui(muted ? colors.textSecondary : colors.textPrimary, weight: FontWeight.w600),
                    ),
                    if (notes.isNotEmpty)
                      Text.rich(
                        TextSpan(
                          children: [
                            for (final (index, note) in notes.indexed) ...[
                              if (index > 0) const TextSpan(text: '\u00a0· '),
                              note,
                            ],
                          ],
                        ),
                        style: sizes.meta(colors.textSecondary),
                      ),
                  ],
                ),
              ),
              if (onTap != null) LineIcon(LineIcons.caretRight, size: 16, color: colors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// 气泡保留行内引用，其他对话写来的正文按 Markdown 显示。预览和“需要你”的弹层直接显示全文。
class LongText extends StatelessWidget {
  const LongText(this.id, this.text, {super.key, this.span, this.foldedTags});

  final String? id;
  final String text;
  final TextSpan? span;
  final Widget? Function(int visibleEnd)? foldedTags;

  static const _long = 12;
  static const _shown = 8;

  /// 按正文可用宽度估算行数，外文字母算半个汉字。
  bool _isLong(double columns) {
    var lines = 0;
    for (final line in text.split('\n')) {
      final width = line.runes.fold(0.0, (sum, char) => sum + (char > 0x2e7f ? 1 : 0.5));
      lines += line.isEmpty ? 1 : (width / columns).ceil();
      if (lines > _long) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final style = context.sizes.body(context.colors.textPrimary);
    final view = context.findAncestorStateOfType<TimelineViewState>();
    final id = this.id;
    // 收起时不能选字，免得选到看不见的内容。
    Widget body({int? maxLines, bool selectable = true}) {
      final key = id != null && selectable ? view?.textKey(id) : null;
      if (span == null) {
        return MarkdownText(text, key: key, id: id, foreign: true, selectable: selectable, summary: !selectable);
      }
      final body = Text.rich(span!, style: style, maxLines: maxLines);
      return selectable ? SelectableBody(key: key, child: body) : body;
    }

    if (view == null || id == null) return body();
    final size = MediaQuery.textScalerOf(context).scale(style.fontSize!);
    final line = size * style.height!;
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth <= 0 || !_isLong(bounds.maxWidth / size)) return body();
        final open = view.isOpen(id);
        Widget? tags;
        if (!open && foldedTags != null) {
          // 用正文相同的字号、宽度和换行规则定位最后一个可见字符。
          final painter = TextPainter(
            text: TextSpan(style: DefaultTextStyle.of(context).style.merge(style), children: [span!]),
            locale: Localizations.localeOf(context),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: _shown,
          )..layout(maxWidth: bounds.maxWidth);
          final last = painter.computeLineMetrics().last;
          final at = painter.getPositionForOffset(Offset(last.left, last.baseline));
          tags = foldedTags!(painter.getLineBoundary(at).end);
          painter.dispose();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (open)
              body()
            else
              EdgeFade(
                bottom: (0, line * 2),
                child: span != null
                    ? body(maxLines: _shown, selectable: false)
                    : ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: line * _shown),
                        child: SingleChildScrollView(
                          primary: false,
                          physics: const NeverScrollableScrollPhysics(),
                          child: body(selectable: false),
                        ),
                      ),
              ),
            FoldButton(id, open: Strings.of(context).showLess, closed: Strings.of(context).briefMore),
            ?tags,
          ],
        );
      },
    );
  }
}

/// 展开或收起 [id]，[open] 和 [closed] 是两种状态下的文字。
class FoldButton extends StatelessWidget {
  const FoldButton(this.id, {super.key, required this.open, required this.closed});

  final String id;
  final String open;
  final String closed;

  @override
  Widget build(BuildContext context) {
    final view = context.findAncestorStateOfType<TimelineViewState>();
    if (view == null) return const SizedBox();
    return TextButton(
      onPressed: () => view.toggle(context, id),
      style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: EdgeInsets.zero),
      child: Text(view.isOpen(id) ? open : closed),
    );
  }
}

/// 话题交回后还要做的事，已经记进 Domo 的任务。
class NextTasks extends StatelessWidget {
  const NextTasks(this.tasks, {super.key});

  final List<TopicTask> tasks;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final text = context.sizes.ui(colors.textBody);
    final title = context.sizes.ui(colors.textPrimary, weight: FontWeight.w600);
    return _Block(
      color: colors.hover,
      children: [
        Text('${strings.resultTasks} ${tasks.length}', style: title),
        for (final TopicTask(title: name, :request, :decision) in tasks)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text('•', style: text),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: '$name ', style: title),
                      TextSpan(text: request),
                      if (decision != null)
                        TextSpan(
                          text: '\n${strings.resultDecision} · $decision',
                          style: TextStyle(color: colors.waiting),
                        ),
                    ],
                  ),
                  style: text,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// 还没解决的问题。
class OpenIssues extends StatelessWidget {
  const OpenIssues(this.issues, {super.key});

  final List<String> issues;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final text = context.sizes.ui(colors.textBody);
    return _Block(
      color: colors.hover,
      children: [
        Text(
          '${Strings.of(context).openIssues} ${issues.length}',
          style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
        ),
        for (final issue in issues)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text('•', style: text),
              Expanded(child: Text(issue, style: text)),
            ],
          ),
      ],
    );
  }
}

/// 派出的任务停下来，要用户拿主意的事。
class NeedsDecision extends StatelessWidget {
  const NeedsDecision(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return _Block(
      color: colors.waitingSurface,
      children: [Text(text, style: context.sizes.ui(colors.textPrimary))],
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.color, required this.children});

  final Color color;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(color: color, borderRadius: TenonRadius.sm),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 4, children: children),
  );
}
