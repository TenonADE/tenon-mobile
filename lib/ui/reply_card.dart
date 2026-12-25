import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'tokens.gen.dart';

/// 背景上的白卡片，用在回复和等用户处理的事上。
///
/// 一轮回复在列表里是好几行，每行画卡片的一段，[first] 和 [last] 是这张卡片的首尾，中间的上下相接。
class ReplyCard extends StatelessWidget {
  const ReplyCard({required this.padding, required this.child, super.key, this.first = true, this.last = true});

  final bool first;
  final bool last;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return CustomPaint(
      painter: _CardPainter(first: first, last: last, color: colors.raised, shadow: colors.shadow1.single),
      // 里面按下时的底色画在卡片上面。留白放在里面，点在留白上也能算到靠边的链接标签。
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class _CardPainter extends CustomPainter {
  const _CardPainter({required this.first, required this.last, required this.color, required this.shadow});

  final bool first;
  final bool last;
  final Color color;
  final BoxShadow shadow;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = Radius.circular(RadiusTokens.radiusLg);
    const outside = 24.0;
    // 相接的一侧多画 1 像素，免得高度不是整数时露出缝。
    canvas
      ..save()
      ..clipRect(
        Rect.fromLTRB(
          -outside,
          first ? -outside : 0,
          size.width + outside,
          last ? size.height + outside : size.height + 1,
        ),
      );
    final shape = RRect.fromLTRBAndCorners(
      0,
      first ? 0 : -outside,
      size.width,
      last ? size.height : size.height + outside,
      topLeft: radius,
      topRight: radius,
      bottomLeft: radius,
      bottomRight: radius,
    );
    canvas
      ..drawRRect(shape.shift(shadow.offset).inflate(shadow.spreadRadius), shadow.toPaint())
      ..drawRRect(shape, Paint()..color = color)
      ..restore();
  }

  @override
  bool shouldRepaint(_CardPainter old) =>
      old.first != first || old.last != last || old.color != color || old.shadow != shadow;
}
