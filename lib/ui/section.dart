import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'app_shell.dart';
import 'card.dart';
import 'fold.dart';
import 'line_icon.dart';
import 'round_button.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 普通列表和表单的内容区。背景仍由整页绘制。
class PageArea extends StatelessWidget {
  const PageArea({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Center(child: SizedBox(width: 768, child: child)),
  );
}

/// 首页和配对页的大标题。
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(text, style: context.sizes.page(context.colors.textPrimary));
}

/// 从别的页面进来的页面的顶栏：返回、居中的标题和右上角的操作。
class PageBar extends StatelessWidget {
  const PageBar(this.title, {super.key, this.onBack, this.trailing, this.flat = false});

  final String title;

  /// 不在 [Navigator] 里的页面自己关掉。
  final VoidCallback? onBack;

  /// 右上角的操作。
  final Widget? trailing;
  final bool flat;

  @override
  Widget build(BuildContext context) => Padding(
    padding: flat ? const EdgeInsets.all(4) : const EdgeInsets.fromLTRB(12, 4, 12, 8),
    child: Row(
      spacing: 8,
      children: [
        if (onBack != null || AppShell.backOf(context))
          RoundButton(
            LineIcons.caretLeft,
            label: Strings.of(context).back,
            raised: !flat,
            plain: flat,
            onPressed: onBack ?? () => Navigator.maybePop(context),
          )
        else
          const SizedBox.square(dimension: 44),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: context.sizes.title(context.colors.textPrimary),
          ),
        ),
        trailing ?? const SizedBox(width: 44),
      ],
    ),
  );
}

/// 灰底上的一张卡片，分组标题放在卡片上方外部。[divided] 时行间有分隔线。
class Section extends StatelessWidget {
  const Section({required this.children, super.key, this.title, this.trailing, this.divided = false});

  final String? title;
  final Widget? trailing;
  final bool divided;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(SpaceTokens.space12, 0, SpaceTokens.space12, SpaceTokens.space12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null || trailing != null)
            Padding(
              padding: EdgeInsets.fromLTRB(
                SpaceTokens.space16,
                SpaceTokens.space4,
                trailing == null ? SpaceTokens.space16 : SpaceTokens.space4,
                SpaceTokens.space4,
              ),
              child: Row(
                children: [
                  if (title case final title?)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: SpaceTokens.space4),
                        child: Text(title, style: context.sizes.meta(colors.textSecondary, weight: FontWeight.w600)),
                      ),
                    )
                  else
                    const Spacer(),
                  ?trailing,
                ],
              ),
            ),
          PageCard(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: SpaceTokens.space4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (index, child) in children.indexed) ...[
                    if (divided && index > 0)
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: SpaceTokens.space16,
                        endIndent: SpaceTokens.space16,
                        color: colors.borderSubtle,
                      ),
                    child,
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 设置里能点开的一行，[value] 是当前的取值。分栏时右边正显示它就是 [selected]。
class SettingRow extends StatelessWidget {
  const SettingRow(
    this.label, {
    super.key,
    this.icon,
    this.leading,
    this.value,
    this.description,
    this.trailing,
    this.onTap,
    this.expanded,
    this.selected = false,
  });

  final String label;
  final LineIconData? icon;
  final Widget? leading;
  final String? value;
  final String? description;
  final Widget? trailing;
  final bool? expanded;
  final bool selected;

  /// 为 null 时只显示取值。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      child: Container(
        color: selected ? colors.selected : null,
        constraints: BoxConstraints(minHeight: context.sizes.row),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            spacing: SpaceTokens.space4,
            children: [
              Row(
                spacing: SpaceTokens.space12,
                children: [
                  ?leading,
                  if (icon case final icon?)
                    LineIcon(icon, size: context.sizes.iconToolbar, color: colors.textSecondary),
                  if (description != null && value != null)
                    Expanded(
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: SpaceTokens.space12,
                        children: [
                          Text(label, style: context.sizes.ui(colors.textPrimary)),
                          Text(value!, style: context.sizes.meta(colors.textTertiary)),
                        ],
                      ),
                    )
                  else
                    Expanded(child: Text(label, style: context.sizes.ui(colors.textPrimary))),
                  if (value case final value? when description == null)
                    // 左栏窄，字号放大后折行，不挤掉名称。
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.5),
                      child: Text(value, style: context.sizes.meta(colors.textTertiary)),
                    ),
                  ?trailing,
                  if (onTap != null && trailing == null)
                    FoldCaret(expanded == true, size: context.sizes.icon, color: colors.textTertiary),
                ],
              ),
              if (description case final text?) Text(text, style: context.sizes.meta(colors.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 移除、删除这类红色的一行。
class RemoveRow extends StatelessWidget {
  const RemoveRow(this.label, {required this.onTap, super.key});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = context.colors.error;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: context.sizes.row),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
          child: Row(
            spacing: SpaceTokens.space12,
            children: [
              LineIcon(LineIcons.trash, size: context.sizes.iconToolbar, color: color),
              Expanded(child: Text(label, style: context.sizes.ui(color))),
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
