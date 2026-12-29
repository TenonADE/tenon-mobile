import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'theme.dart';

/// 取色器的预设是可选的原色，实际使用前还要按当前主题调整对比度。
const accentChoices = {
  'blue': Color(0xff116ab6),
  'purple': Color(0xff6a55c4),
  'green': Color(0xff137a56),
  'amber': Color(0xff8d5c0c),
  'rose': Color(0xffb23767),
};

final accentSpectrum = SweepGradient(
  colors: [for (var i = 0; i <= 6; i++) HSVColor.fromAHSV(1, i * 60 % 360, 0.7, 0.9).toColor()],
);

/// 自选一个颜色，取消时返回 null。
Future<Color?> showColorSheet(BuildContext context, Color initial) => showModalBottomSheet<Color>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  constraints: const BoxConstraints(maxWidth: 640),
  builder: (_) => _ColorSheet(initial),
);

class _ColorSheet extends StatefulWidget {
  const _ColorSheet(this.initial);

  final Color initial;

  @override
  State<_ColorSheet> createState() => _ColorSheetState();
}

class _ColorSheetState extends State<_ColorSheet> {
  late HSVColor _color = HSVColor.fromColor(widget.initial);

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final HSVColor(:hue, :saturation, :value) = _color;
    final picked = _color.toColor();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Row(
              spacing: 12,
              children: [
                Expanded(child: Text(strings.accentOption('custom'), style: context.sizes.title(colors.textPrimary))),
                Text(
                  '#${picked.toARGB32().toRadixString(16).substring(2)}',
                  style: context.sizes.code(colors.textSecondary),
                ),
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: picked, shape: BoxShape.circle),
                ),
              ],
            ),
            _Band(
              label: strings.colorHue,
              value: hue / 360,
              colors: [for (var i = 0; i <= 6; i++) HSVColor.fromAHSV(1, i * 60 % 360, 1, 1).toColor()],
              onChanged: (value) => setState(() => _color = _color.withHue(value * 359.9)),
            ),
            _Band(
              label: strings.colorSaturation,
              value: saturation,
              colors: [_color.withSaturation(0).toColor(), _color.withSaturation(1).toColor()],
              onChanged: (value) => setState(() => _color = _color.withSaturation(value)),
            ),
            _Band(
              label: strings.colorBrightness,
              value: value,
              colors: [_color.withValue(0).toColor(), _color.withValue(1).toColor()],
              onChanged: (value) => setState(() => _color = _color.withValue(value)),
            ),
            FilledButton(onPressed: () => Navigator.pop(context, picked), child: Text(strings.colorUse)),
          ],
        ),
      ),
    );
  }
}

/// 一条渐变色带，拖动选取。
class _Band extends StatelessWidget {
  const _Band({required this.label, required this.value, required this.colors, required this.onChanged});

  final String label;
  final double value;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 72, child: Text(label, style: context.sizes.meta(context.colors.textSecondary))),
      Expanded(
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: 14,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: colors),
                borderRadius: TenonRadius.full,
              ),
            ),
            SliderTheme(
              data: const SliderThemeData(
                trackHeight: 14,
                activeTrackColor: Colors.transparent,
                inactiveTrackColor: Colors.transparent,
                thumbColor: Colors.white,
                overlayShape: RoundSliderOverlayShape(overlayRadius: 22),
              ),
              child: Slider(
                value: value,
                onChanged: onChanged,
                semanticFormatterCallback: (value) => '$label ${(value * 100).round()}%',
              ),
            ),
          ],
        ),
      ),
    ],
  );
}
