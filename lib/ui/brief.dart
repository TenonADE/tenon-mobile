import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../l10n/strings.dart';
import 'glass.dart';
import 'markdown.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// 回复卡片里再套的一块。
class BriefBox extends StatelessWidget {
  const BriefBox({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.code,
    borderRadius: TenonRadius.md,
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

  final IconData icon;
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
                decoration: BoxDecoration(shape: BoxShape.circle, color: muted ? colors.field : colors.selected),
                child: Icon(icon, size: 20, color: muted ? colors.textTertiary : colors.link),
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
              if (onTap != null) Icon(PhosphorIcons.caretRight, size: 14, color: colors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// 其他对话写来的 Markdown 正文，长的先收起一部分。“需要你”的弹层不能折叠，直接显示全文。
class LongText extends StatelessWidget {
  const LongText(this.id, this.text, {super.key});

  final String id;
  final String text;

  /// 按手机上每行约 20 个汉字估算行数，外文字母算半个。超过 [_long] 行就先收起，露出 [_shown] 行。
  static const _long = 12;
  static const _shown = 8;

  static int _lines(String text) => text
      .split('\n')
      .map((line) => (line.runes.fold(0.0, (width, char) => width + (char > 0x2e7f ? 1 : 0.5)) / 20).ceil())
      .fold(0, (sum, lines) => sum + lines);

  @override
  Widget build(BuildContext context) {
    final view = context.findAncestorStateOfType<TimelineViewState>();
    if (view == null || _lines(text) <= _long) return MarkdownText(text, foreign: true);
    final open = view.isOpen(id);
    final style = context.sizes.body(context.colors.textBody);
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (open)
          MarkdownText(text, foreign: true)
        else
          EdgeFade(
            bottom: (0, line * 2),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: line * _shown),
              child: SingleChildScrollView(
                primary: false,
                physics: const NeverScrollableScrollPhysics(),
                child: MarkdownText(text, foreign: true),
              ),
            ),
          ),
        FoldButton(id, open: Strings.of(context).showLess, closed: Strings.of(context).briefMore),
      ],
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
      children: [
        Text(Strings.of(context).resultDecision, style: context.sizes.ui(colors.waiting, weight: FontWeight.w600)),
        Text(text, style: context.sizes.ui(colors.textPrimary)),
      ],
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
