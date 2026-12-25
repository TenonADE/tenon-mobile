import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 底部页签里各页的大标题。
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(text, style: context.sizes.page(context.colors.textPrimary));
}

/// 圆角卡片里的一组行，行间有分隔线。
class Section extends StatelessWidget {
  const Section({required this.children, super.key, this.title, this.icon});

  final String? title;
  final IconData? icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title case final title?)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
              child: Row(
                spacing: 6,
                children: [
                  if (icon != null) Icon(icon, size: 14, color: colors.textTertiary),
                  Expanded(
                    child: Text(
                      title,
                      overflow: TextOverflow.ellipsis,
                      style: context.sizes.meta(colors.textTertiary, weight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          Material(
            color: colors.raised,
            clipBehavior: Clip.antiAlias,
            borderRadius: TenonRadius.lg,
            child: Column(
              children: [
                for (final (index, child) in children.indexed) ...[
                  if (index > 0) Divider(height: 1, thickness: 1, color: colors.borderSubtle),
                  child,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 列表为空时的说明，还在读取时显示加载。
class EmptyHint extends StatelessWidget {
  const EmptyHint(this.title, this.hint, {required this.loading, super.key});

  final String title;
  final String hint;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 96),
      child: loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              spacing: 6,
              children: [
                Text(title, style: context.sizes.ui(colors.textPrimary)),
                Text(hint, textAlign: TextAlign.center, style: context.sizes.meta(colors.textTertiary)),
              ],
            ),
    );
  }
}
