import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 半透明的玻璃底，模糊下面的内容，用在悬浮的底栏和任务页顶栏。
class Glass extends StatelessWidget {
  const Glass({required this.shadows, required this.child, super.key});

  final List<BoxShadow> shadows;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _Shadow(shadows),
    child: ClipRRect(
      borderRadius: TenonRadius.full,
      child: BackdropFilter(
        filter: ImageFilter.compose(
          outer: ColorFilter.saturation(1.5),
          inner: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        ),
        child: Material(color: context.colors.glass, child: child),
      ),
    ),
  );
}

/// 只画在外面的阴影，免得从半透明的底下透出来。
class _Shadow extends CustomPainter {
  const _Shadow(this.shadows);

  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = TenonRadius.full.toRRect(Offset.zero & size);
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect((Offset.zero & size).inflate(100))
        ..addRRect(shape),
    );
    for (final shadow in shadows) {
      canvas.drawRRect(shape.shift(shadow.offset).inflate(shadow.spreadRadius), shadow.toPaint());
    }
  }

  @override
  bool shouldRepaint(_Shadow old) => old.shadows != shadows;
}

/// 列表滚到悬浮的顶栏和底栏下面时逐渐隐去。[top] 和 [bottom] 是从边缘算起的一段：外侧全隐，内侧全显。
class EdgeFade extends StatelessWidget {
  const EdgeFade({required this.child, super.key, this.top, this.bottom});

  final (double, double)? top;
  final (double, double)? bottom;
  final Widget child;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (rect) {
      final (topOut, topIn) = top ?? (0, 0);
      final (bottomOut, bottomIn) = bottom ?? (0, 0);
      const shown = Color(0xff000000);
      const hidden = Color(0x00000000);
      return LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [if (top == null) shown else hidden, shown, shown, if (bottom == null) shown else hidden],
        stops: [topOut / rect.height, topIn / rect.height, 1 - bottomIn / rect.height, 1 - bottomOut / rect.height],
      ).createShader(rect);
    },
    child: child,
  );
}
