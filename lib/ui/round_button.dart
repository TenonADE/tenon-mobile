import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 圆形的图标按钮，点击范围 44。[raised] 时浮在灰底上，否则是输入框那样的浅底。
class RoundButton extends StatelessWidget {
  const RoundButton(this.icon, {required this.label, required this.onPressed, super.key, this.raised = false});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool raised;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: raised ? colors.shadow1 : null),
      child: IconButton(
        onPressed: onPressed,
        tooltip: label,
        icon: Icon(icon, size: context.sizes.iconToolbar),
        style: IconButton.styleFrom(
          fixedSize: const Size.square(44),
          padding: EdgeInsets.zero,
          // 阴影和按钮一样大。
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: colors.textPrimary,
          backgroundColor: raised ? colors.raised : colors.field,
        ),
      ),
    );
  }
}
