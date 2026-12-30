import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 占满一行的分段选择。[onChanged] 为 null 时不能改。
class Segments<T> extends StatelessWidget {
  const Segments(this.options, {required this.selected, required this.onChanged, super.key});

  final Map<T, String> options;
  final T selected;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final light = Theme.of(context).brightness == Brightness.light;
    return Opacity(
      opacity: onChanged == null ? 0.5 : 1,
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(color: colors.field, borderRadius: TenonRadius.full),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final MapEntry(key: value, value: label) in options.entries)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: value == selected,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onChanged == null ? null : () => onChanged!(value),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: DecoratedBox(
                        decoration: value == selected
                            ? BoxDecoration(
                                color: light ? colors.raised : Color.alphaBlend(colors.selected, colors.field),
                                borderRadius: TenonRadius.full,
                                boxShadow: colors.shadow1,
                              )
                            : const BoxDecoration(),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label,
                              style: value == selected
                                  ? context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)
                                  : context.sizes.ui(colors.textSecondary, weight: FontWeight.w500),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
