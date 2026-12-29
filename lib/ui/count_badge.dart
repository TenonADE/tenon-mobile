import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 图标旁边需要你的件数。
class CountBadge extends StatelessWidget {
  const CountBadge(this.count, {super.key, required this.label});

  final int count;

  /// 给读屏用。
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Container(
        height: 16,
        constraints: const BoxConstraints(minWidth: 16),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(borderRadius: TenonRadius.full, color: colors.waiting),
        child: Center(
          widthFactor: 1,
          child: Text(
            count > 99 ? '99+' : '$count',
            textScaler: TextScaler.noScaling,
            style: context.sizes.micro(colors.sidebar, weight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}
