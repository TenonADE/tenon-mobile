import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'card.dart';
import 'joint.dart';
import 'theme.dart';

/// 放在背景上的一页，写法见 `../design/SPEC.md` 的“主题”。
///
/// 平板横屏时整个窗口共用外壳的一张，里面的页面不再画。
class Wall extends StatelessWidget {
  const Wall({required this.child, super.key, this.home = false, this.chat = false, this.shown = true, this.side = 0});

  final Widget child;

  final bool home;
  final bool chat;

  /// 为 false 时只有 [child]，来回切换不重建它。
  final bool shown;

  /// 左栏的宽度，压印从它右边开始。
  final double side;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      if (shown)
        Positioned.fill(
          child: WallPaper(home: home, chat: chat, side: side),
        ),
      child,
    ],
  );
}

/// 背景本身。首页中央有光，其他页面可以铺榫卯压印。
class WallPaper extends StatelessWidget {
  const WallPaper({super.key, this.home = false, this.chat = false, this.side = 0});

  final bool home;
  final bool chat;
  final double side;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final flat = chat && !colors.replyCards;
    Widget paint([ui.Image? joint]) => CustomPaint(
      painter: WallPainter(colors, joint: joint, side: side, home: home, flat: flat),
    );
    // 单独一层，上面滚动时不重画。
    return RepaintBoundary(
      child: switch (home || flat ? null : colors.joint) {
        null => paint(),
        final joint => FutureBuilder(
          future: jointTile(joint, MediaQuery.devicePixelRatioOf(context)),
          builder: (_, tile) => paint(tile.data),
        ),
      },
    );
  }
}

class WallPainter extends CustomPainter {
  const WallPainter(this.colors, {this.joint, this.side = 0, this.home = false, this.flat = false});

  final bool home;
  final bool flat;

  final TenonColors colors;

  /// 压印的一块，平铺在渐变上。
  final ui.Image? joint;

  /// 左边这么宽没有压印。
  final double side;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas.drawRect(area, Paint()..color = colors['wall.base']);
    // 圆心在一角，宽高各占这么多，到边缘完全透明。先画的在下面。
    for (final (name, corner, width, height) in [
      ('wall.bottom-right', const Offset(1, 1), 0.8, 0.85),
      ('wall.top-right', const Offset(1, 0), 0.75, 0.85),
      ('wall.top-left', Offset.zero, 0.75, 0.85),
      if (home) ('wall.glow', const Offset(0.5, 0.42), 0.48, 0.46),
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
    final content = Rect.fromLTRB(side, 0, size.width, size.height);
    if (flat) canvas.drawRect(content, Paint()..color = colors['wall.veil']);
    if (joint case final joint?) {
      final scale = jointSize / joint.width;
      canvas.drawRect(
        content,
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
  bool shouldRepaint(WallPainter old) =>
      old.colors != colors || old.joint != joint || old.side != side || old.home != home || old.flat != flat;
}

/// 直接放在背景上的小字，垫一张小卡片才看得清。
class WallNote extends StatelessWidget {
  const WallNote({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      CardBox(radius: TenonRadius.xl, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: child);
}
