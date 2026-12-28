import 'package:material_ui/material_ui.dart';
import 'package:path_parsing/path_parsing.dart';

import 'icons.gen.dart';

export 'icons.gen.dart';

/// 界面里的线条图标，用法和 `Icon` 相同，尺寸和颜色默认跟随 [IconTheme]。
class LineIcon extends StatelessWidget {
  const LineIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
    this.selected = false,
    this.filled = false,
  });

  final LineIconData icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  /// 选中时垫一层同色的淡底。
  final bool selected;

  /// 填实，只用于停止按钮和置顶标记。
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final size = this.size ?? theme.size!;
    final color = this.color ?? theme.color!;
    return Semantics(
      label: semanticLabel,
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          // 外面给的格子更大时图标不跟着变大。
          child: Center(
            child: CustomPaint(
              size: Size.square(size),
              painter: _LinePainter(
                icon,
                color: color.withValues(alpha: color.a * theme.opacity!),
                selected: selected,
                filled: filled,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.icon, {required this.color, required this.selected, required this.filled});

  final LineIconData icon;
  final Color color;
  final bool selected;
  final bool filled;

  /// 每段路径只解析一次。
  static final _paths = <String, Path>{};

  static Path _path(String data) => _paths.putIfAbsent(data, () => svgPath(data));

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    final fill = Paint()..color = color;
    canvas.scale(scale);
    if (selected) {
      canvas.drawPath(_path(icon.tone), Paint()..color = color.withValues(alpha: color.a * LineIconData.toneOpacity));
    }
    if (filled) canvas.drawPath(_path(icon.line), fill);
    canvas
      ..drawPath(
        _path(icon.line),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          // 画布已经缩放，除回去才是实际的线宽。
          ..strokeWidth = LineIconData.strokeWidth(size.width) / scale,
      )
      ..drawPath(_path(icon.dots), fill);
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.icon != icon || old.color != color || old.selected != selected || old.filled != filled;
}

/// 解析 SVG 路径。
Path svgPath(String data, {PathFillType fill = PathFillType.nonZero}) {
  final path = Path()..fillType = fill;
  writeSvgPathDataToPath(data, _PathProxy(path));
  return path;
}

class _PathProxy extends PathProxy {
  _PathProxy(this.path);

  final Path path;

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);

  @override
  void lineTo(double x, double y) => path.lineTo(x, y);

  @override
  void cubicTo(double x1, double y1, double x2, double y2, double x3, double y3) =>
      path.cubicTo(x1, y1, x2, y2, x3, y3);

  @override
  void close() => path.close();
}
