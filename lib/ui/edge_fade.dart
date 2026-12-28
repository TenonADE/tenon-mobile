import 'package:material_ui/material_ui.dart';

/// 列表滚到悬浮的顶栏下面，或屏幕底部时逐渐隐去。[top] 和 [bottom] 是从边缘算起的一段：外侧全隐，内侧全显。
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
