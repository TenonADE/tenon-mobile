import 'package:material_ui/material_ui.dart';

import 'line_icon.dart';
import 'theme.dart';

/// 图标按钮，点击范围 44。默认浅底，[raised] 使用浮起的圆底，[plain] 仅显示图标。
class RoundButton extends StatelessWidget {
  const RoundButton(
    this.icon, {
    required this.label,
    required this.onPressed,
    super.key,
    this.raised = false,
    this.plain = false,
  }) : assert(!plain || !raised);

  final LineIconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool raised;
  final bool plain;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: raised ? colors.shadow2 : null),
      child: IconButton(
        onPressed: onPressed,
        tooltip: label,
        icon: LineIcon(icon, size: context.sizes.iconToolbar),
        style: IconButton.styleFrom(
          fixedSize: const Size.square(44),
          padding: EdgeInsets.zero,
          // 阴影和按钮一样大。
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: colors.textPrimary,
          backgroundColor: plain
              ? Colors.transparent
              : raised
              ? colors.raised
              : colors.field,
        ),
      ),
    );
  }
}
