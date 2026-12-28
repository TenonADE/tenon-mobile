import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'app_shell.dart';
import 'theme.dart';

/// 背景上的一张卡片：会话页的顶栏、提示、输入区和悬浮的小字。回复用 `ReplyCard`。
class CardBox extends StatelessWidget {
  const CardBox({
    required this.child,
    super.key,
    this.radius = TenonRadius.lg,
    this.padding = EdgeInsets.zero,
    this.color,
    this.lift = true,
  });

  final BorderRadius radius;
  final EdgeInsets padding;

  /// 不写时是卡片的底色。
  final Color? color;

  /// 托盘里的一层贴着托盘，没有外层阴影。
  final bool lift;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: CardPainter(context.colors, radius: radius, color: color, lift: lift),
    child: Material(
      type: MaterialType.transparency,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// 整页里的一张卡片。单列时在灰底上，没有边和阴影。分栏时在背景上，和其他卡片一样。
class PageCard extends StatelessWidget {
  const PageCard({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final split = AppShell.splitOf(context);
    return CustomPaint(
      painter: split ? CardPainter(colors, radius: TenonRadius.lg) : null,
      child: Material(
        color: split ? Colors.transparent : colors.raised,
        borderRadius: TenonRadius.lg,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

/// 背景上的卡片共用的画法：阴影、1 像素的外边、底色和顶部内侧的亮线，规则见 `../design/SPEC.md` 的“圆角、间距和阴影”。
///
/// 一张卡片可以由上下相接的几段拼成，[first] 和 [last] 是这一段是不是首尾。
class CardPainter extends CustomPainter {
  const CardPainter(
    this.colors, {
    required this.radius,
    this.color,
    this.top,
    this.edge = true,
    this.lift = true,
    this.first = true,
    this.last = true,
  });

  final TenonColors colors;
  final BorderRadius radius;
  final Color? color;

  /// 由上往下渐变到 [color]。
  final Color? top;
  final bool edge;
  final bool lift;
  final bool first;
  final bool last;

  /// 阴影最多伸出这么远。
  static const _reach = 64.0;

  @override
  void paint(Canvas canvas, Size size) {
    final Size(:width, :height) = size;
    final shape = radius.toRRect(Rect.fromLTRB(0, first ? 0 : -_reach, width, last ? height : height + _reach));
    final area = Rect.fromLTRB(-_reach, first ? -_reach : 0, width + _reach, last ? height + _reach : height);
    canvas
      ..save()
      ..clipRect(area)
      ..save()
      // 阴影只画在外面，免得从半透明的底下透出来。
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(area)
          ..addRRect(shape),
      );
    for (final shadow in [...colors.shadow1, if (lift) colors.shadowLift]) {
      canvas.drawRRect(shape.shift(shadow.offset).inflate(shadow.spreadRadius), shadow.toPaint());
    }
    canvas.restore();
    if (edge) canvas.drawDRRect(shape.inflate(1), shape, Paint()..color = colors['border.card']);
    canvas.restore();

    final base = color ?? colors.raised;
    final fill = Paint()..color = base;
    if (top case final top?) fill.shader = ui.Gradient.linear(Offset.zero, Offset(0, height), [top, base]);
    canvas
      ..save()
      // 相接的一侧多画 1 像素，免得高度不是整数时露出缝。
      ..clipRect(Rect.fromLTRB(0, 0, width, last ? height : height + 1))
      ..drawRRect(shape, fill);
    if (first) {
      canvas
        ..clipRRect(shape)
        ..drawPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(shape.outerRect.inflate(1))
            ..addRRect(shape.shift(const Offset(0, 1))),
          Paint()..color = colors['border.highlight'],
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(CardPainter old) =>
      old.colors != colors ||
      old.radius != radius ||
      old.color != color ||
      old.top != top ||
      old.edge != edge ||
      old.lift != lift ||
      old.first != first ||
      old.last != last;
}
