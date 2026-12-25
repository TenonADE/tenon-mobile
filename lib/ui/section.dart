import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../l10n/strings.dart';
import 'round_button.dart';
import 'theme.dart';

/// 底部页签里各页的大标题。
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(text, style: context.sizes.page(context.colors.textPrimary));
}

/// 从别的页面进来的页面的顶栏：返回、居中的标题。
class PageBar extends StatelessWidget {
  const PageBar(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
    child: Row(
      spacing: 8,
      children: [
        RoundButton(
          PhosphorIcons.caretLeft,
          label: Strings.of(context).back,
          raised: true,
          onPressed: () => Navigator.maybePop(context),
        ),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: context.sizes.title(context.colors.textPrimary),
          ),
        ),
        const SizedBox(width: 44),
      ],
    ),
  );
}

/// 灰底上的一张卡片，标题在卡片里面。[divided] 时行间有分隔线。
class Section extends StatelessWidget {
  const Section({required this.children, super.key, this.title, this.divided = false});

  final String? title;
  final bool divided;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Material(
        color: colors.raised,
        borderRadius: TenonRadius.lg,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title case final title?)
                Container(
                  constraints: const BoxConstraints(minHeight: 32),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.centerLeft,
                  child: Text(title, style: context.sizes.meta(colors.link, weight: FontWeight.w600)),
                ),
              for (final (index, child) in children.indexed) ...[
                if (divided && index > 0)
                  Divider(height: 1, thickness: 1, indent: 14, endIndent: 14, color: colors.borderSubtle),
                child,
              ],
            ],
          ),
        ),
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
