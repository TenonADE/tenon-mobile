import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 任务页的背景：几处渐变叠在底色上，或用户的图片。写法见 `../design/SPEC.md` 的“主题”。
class Wall extends StatelessWidget {
  const Wall({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final image = colors.image;
    if (image == null) return CustomPaint(painter: WallPainter(colors), child: child);
    final light = Theme.of(context).brightness == Brightness.light;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors['wall.base'],
        image: DecorationImage(image: MemoryImage(image), fit: BoxFit.cover),
      ),
      child: ColoredBox(
        color: (light ? Colors.white : Colors.black).withValues(alpha: colors.veil),
        child: child,
      ),
    );
  }
}

class WallPainter extends CustomPainter {
  const WallPainter(this.colors);

  final TenonColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas.drawColor(colors['wall.base'], BlendMode.srcOver);
    // 圆心在一角，宽高各占这么多，到 [end] 处完全透明。先画的在下面。
    for (final (name, corner, width, height, end) in const [
      ('wall.bottom-right', Offset(1, 1), 0.85, 0.85, 0.72),
      ('wall.top-right', Offset(1, 0), 0.8, 0.85, 0.74),
      ('wall.top-left', Offset.zero, 0.85, 0.9, 0.72),
    ]) {
      final color = colors[name];
      final ellipse = Matrix4.identity()
        ..translateByDouble(corner.dx * size.width, corner.dy * size.height, 0, 1)
        ..scaleByDouble(width * size.width, height * size.height, 1, 1);
      canvas.drawRect(
        area,
        Paint()
          ..shader = ui.Gradient.radial(
            Offset.zero,
            1,
            [color, color.withValues(alpha: 0)],
            [0, end],
            TileMode.clamp,
            ellipse.storage,
          ),
      );
    }
  }

  @override
  bool shouldRepaint(WallPainter old) => old.colors != colors;
}

/// 直接放在背景上的小字，垫一层玻璃底才看得清。
class WallNote extends StatelessWidget {
  const WallNote({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: context.colors.glass, borderRadius: TenonRadius.xl),
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: child),
  );
}
