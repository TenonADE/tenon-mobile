import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import 'line_icon.dart';
import 'project_face.dart';
import 'theme.dart';
import 'tokens.gen.dart';

class ShapePicker extends StatelessWidget {
  const ShapePicker({
    required this.project,
    required this.allowNone,
    required this.onChanged,
    super.key,
  });

  final Project project;
  final bool allowNone;
  final void Function({ProjectAvatarShape? shape, bool? noBackground}) onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final bare = allowNone && project.avatarNoBackground == true;
    final savedShape = project.avatarShape ?? ProjectAvatarShape.circle;
    final options = <(String, ProjectAvatarShape?, bool)>[
      for (final shape in ProjectAvatarShape.values) (shape.value, shape, false),
      if (allowNone) ('none', null, true),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(strings.projectShape, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
          Row(
            spacing: 6,
            children: [
              for (final (key, shape, noBackground) in options)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final selected = noBackground ? bare : !bare && savedShape == shape;
                      return Semantics(
                        selected: selected,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            // 头像本身用 field，按钮底色要能衬出轮廓。
                            backgroundColor: colors['surface.block'],
                            shape: RoundedRectangleBorder(borderRadius: TenonRadius.md),
                            side: selected ? BorderSide(color: colors.link, width: 1.5) : BorderSide.none,
                            minimumSize: const Size(44, 66),
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                          ),
                          onPressed: () {
                            if (selected) return;
                            onChanged(
                              shape: shape,
                              noBackground: noBackground ? true : (allowNone ? false : null),
                            );
                          },
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 4,
                            children: [
                              ProjectFace(project, size: 30, shape: shape ?? savedShape, noBackground: noBackground),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  strings.projectShapeName(key),
                                  style: context.sizes.meta(
                                    selected ? colors.link : colors.textPrimary,
                                    weight: selected ? FontWeight.w600 : FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 颜色圆点占 32，整个触摸区至少 44。窄屏把八个颜色排成两行。
class LetterBackground extends StatelessWidget {
  const LetterBackground({required this.automatic, required this.value, required this.onChanged, super.key});

  final ProjectLetterColor automatic;
  final ProjectLetterColor? value;
  final ValueChanged<ProjectLetterColor?> onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final label = strings.letterColor((value ?? automatic).value);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                Text(strings.projectBackground, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
                const SizedBox(width: 8),
                Expanded(child: Text(label, style: context.sizes.meta(colors.textSecondary))),
                Semantics(
                  selected: value == null,
                  child: TextButton(
                    onPressed: () => onChanged(null),
                    style: TextButton.styleFrom(
                      foregroundColor: value == null ? colors.link : colors.textSecondary,
                      backgroundColor: value == null ? colors.selected : colors.field,
                    ),
                    child: Text(strings.letterColor('auto')),
                  ),
                ),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, box) {
              final width = box.maxWidth / (box.maxWidth >= 8 * 44 ? 8 : 4);
              return Wrap(
                children: [
                  for (final color in ProjectLetterColor.values)
                    Semantics(
                      button: true,
                      label: strings.letterColor(color.value),
                      selected: color == value,
                      child: InkWell(
                        borderRadius: TenonRadius.full,
                        onTap: () => onChanged(color),
                        child: SizedBox(
                          width: width,
                          height: 44,
                          child: Center(
                            child: Container(
                              width: 32,
                              height: 32,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(shape: BoxShape.circle, gradient: letterGradient(color.value)),
                              child: color == value
                                  ? const LineIcon(LineIcons.check, size: 18, color: Colors.white)
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 棋盘只出现在裁剪框和透明选项，头像本身透出所在界面的背景。
class Checkerboard extends CustomPainter {
  const Checkerboard();
  @override
  void paint(Canvas canvas, Size size) {
    const tile = 5.0;
    canvas.drawRect(Offset.zero & size, Paint()..color = AvatarImageTokens.light);
    final paint = Paint()..color = AvatarImageTokens.tile;
    for (var y = 0; y * tile < size.height; y++) {
      for (var x = y % 2; x * tile < size.width; x += 2) {
        canvas.drawRect(Rect.fromLTWH(x * tile, y * tile, tile, tile), paint);
      }
    }
  }

  @override
  bool shouldRepaint(Checkerboard oldDelegate) => false;
}

class ImageBackground extends StatelessWidget {
  const ImageBackground({required this.value, required this.onChanged, super.key});

  final ProjectImageBackground? value;
  final ValueChanged<ProjectImageBackground?> onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(strings.projectBackground, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
          Row(
            spacing: 6,
            children: [
              for (final option in const [null, ...ProjectImageBackground.values])
                Expanded(
                  child: Semantics(
                    selected: option == value,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: value == option ? colors.selected : colors.field,
                        foregroundColor: value == option ? colors.link : colors.textPrimary,
                        shape: RoundedRectangleBorder(borderRadius: TenonRadius.md),
                        side: option == value ? BorderSide(color: colors.link, width: 2) : BorderSide.none,
                        minimumSize: const Size(44, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      onPressed: () => onChanged(option),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          spacing: 6,
                          children: [
                            ClipOval(
                              child: SizedBox.square(
                                dimension: 20,
                                child: option == null
                                    ? const CustomPaint(painter: Checkerboard())
                                    : ColoredBox(color: imageFill(option)),
                              ),
                            ),
                            Text(option == null ? strings.transparent : strings.modeOption(option.value)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
