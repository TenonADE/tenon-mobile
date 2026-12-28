import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'card.dart';
import 'joint.dart';
import 'theme.dart';

/// 首页和会话页的背景：渐变加很淡的榫卯压印，或纯色、用户的图片。写法见 `../design/SPEC.md` 的“主题”。
class Wall extends StatelessWidget {
  const Wall({required this.child, super.key, this.bare = false});

  final Widget child;

  /// 整页文字直接在背景上，不铺压印，图片上垫一层半透明底。
  final bool bare;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final image = colors.image;
    if (image == null) {
      Widget paint([ui.Image? joint]) => CustomPaint(painter: WallPainter(colors, joint: joint));
      return Stack(
        fit: StackFit.passthrough,
        children: [
          // 单独一层，上面滚动时不重画。
          Positioned.fill(
            child: RepaintBoundary(
              child: switch (bare ? null : colors.joint) {
                null => paint(),
                final joint => FutureBuilder(
                  future: jointTile(joint, MediaQuery.devicePixelRatioOf(context)),
                  builder: (_, tile) => paint(tile.data),
                ),
              },
            ),
          ),
          child,
        ],
      );
    }
    final light = Theme.of(context).brightness == Brightness.light;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors['wall.base'],
        image: DecorationImage(image: MemoryImage(image), fit: BoxFit.cover),
      ),
      child: ColoredBox(
        color: (light ? Colors.white : Colors.black).withValues(alpha: colors.veil),
        child: bare ? ColoredBox(color: colors.glass, child: child) : child,
      ),
    );
  }
}

class WallPainter extends CustomPainter {
  const WallPainter(this.colors, {this.joint});

  final TenonColors colors;

  /// 压印的一块，平铺在渐变上。
  final ui.Image? joint;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas.drawColor(colors['wall.base'], BlendMode.srcOver);
    // 圆心在一角，宽高各占这么多，到边缘完全透明。先画的在下面。
    for (final (name, corner, width, height) in const [
      ('wall.bottom-right', Offset(1, 1), 0.8, 0.85),
      ('wall.top-right', Offset(1, 0), 0.75, 0.85),
      ('wall.top-left', Offset.zero, 0.75, 0.85),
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
            null,
            TileMode.clamp,
            ellipse.storage,
          ),
      );
    }
    if (joint case final joint?) {
      final scale = jointSize / joint.width;
      canvas.drawRect(
        area,
        Paint()
          ..shader = ImageShader(
            joint,
            TileMode.repeated,
            TileMode.repeated,
            Matrix4.diagonal3Values(scale, scale, 1).storage,
          ),
      );
    }
  }

  @override
  bool shouldRepaint(WallPainter old) => old.colors != colors || old.joint != joint;
}

/// 直接放在背景上的小字，垫一张小卡片才看得清。
class WallNote extends StatelessWidget {
  const WallNote({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      CardBox(radius: TenonRadius.xl, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: child);
}
