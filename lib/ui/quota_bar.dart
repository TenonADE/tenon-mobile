import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'tokens.gen.dart';

/// 额度 3 档颜色：≤70% 用固定的蓝色，>70% 且 ≤95% 用偏黄色，>95% 用红色。
Color quotaColor(TenonColors colors, num ratio) {
  if (ratio > 0.95) return colors.error;
  if (ratio > 0.7) return colors.caution;
  return colors.normal;
}

/// 4px 高的圆角胶囊额度条，底色为 `surface.field`，填充色按 3 档阈值着色。
class QuotaBar extends StatelessWidget {
  const QuotaBar({required this.ratio, super.key, this.width});

  final num ratio;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fill = quotaColor(colors, ratio);
    final fraction = ratio.toDouble().clamp(0.0, 1.0);
    return SizedBox(
      width: width,
      height: SpaceTokens.space4,
      child: ClipRRect(
        borderRadius: TenonRadius.full,
        child: ColoredBox(
          color: colors.field,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: fraction,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(color: fill, borderRadius: TenonRadius.full),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
