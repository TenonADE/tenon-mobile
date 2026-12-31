import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'app_shell.dart';
import 'theme.dart';

/// 背景上的一张卡片。只有内容从下面滚过的顶栏需要模糊。
class CardBox extends StatelessWidget {
  const CardBox({
    required this.child,
    super.key,
    this.radius = TenonRadius.lg,
    this.padding = EdgeInsets.zero,
    this.color,
    this.lift = true,
    this.blur = false,
  });

  final BorderRadius radius;
  final EdgeInsets padding;
  final Color? color;
  final bool lift;
  final bool blur;
  final Widget child;

  // 保持亮度，把每个通道与亮度的差放大到 1.3 倍。
  static const _s = 1.3;
  static const _r = (1 - _s) * 0.2126;
  static const _g = (1 - _s) * 0.7152;
  static const _b = (1 - _s) * 0.0722;
  static final _filter = ui.ImageFilter.compose(
    outer: const ColorFilter.matrix([
      _r + _s, _g, _b, 0, 0, // 红
      _r, _g + _s, _b, 0, 0, // 绿
      _r, _g, _b + _s, 0, 0, // 蓝
      0, 0, 0, 1, 0,
    ]),
    inner: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
  );

  @override
  Widget build(BuildContext context) {
    final card = CustomPaint(
      painter: CardPainter(context.colors, radius: radius, color: color, lift: lift),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
    if (!blur) return card;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(filter: _filter, child: const SizedBox.expand()),
          ),
        ),
        card,
      ],
    );
  }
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

/// 一张卡片可以由上下相接的几段拼成，[first] 和 [last] 是这一段是不是首尾。
class CardPainter extends CustomPainter {
  const CardPainter(
    this.colors, {
    required this.radius,
    this.color,
    this.mine = false,
    this.lift = true,
    this.first = true,
    this.last = true,
  });

  final TenonColors colors;
  final BorderRadius radius;
  final Color? color;
  final bool mine;
  final bool lift;
  final bool first;
  final bool last;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Size(:width, :height) = size;
    // 最远一层留 3σ 和偏移。接缝处再多延伸一个圆角，让相邻两段的侧边阴影相同。
    final far = colors.shadowLift;
    final reach = (far.blurSigma * 3 + far.offset.dy + far.spreadRadius).ceilToDouble();
    final extend = reach + TenonRadius.lg.topLeft.y;
    final shape = radius.toRRect(Rect.fromLTRB(0, first ? 0 : -extend, width, last ? height : height + extend));
    final area = Rect.fromLTRB(-reach, first ? -reach : 0, width + reach, last ? height + reach : height);
    // 底、边和阴影都只画到同一条硬裁切线，分数像素也不能重复叠色。
    canvas.save();
    if (!first || !last) canvas.clipRect(area, doAntiAlias: false);
    if (lift) {
      canvas
        ..save()
        ..clipPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(area.inflate(1))
            ..addRRect(shape),
        );
      final shadows = mine
          ? [colors.shadowMineFar, colors.shadowMineContact]
          : [colors.shadowLift, colors.shadowCardNear, colors.shadowCardContact];
      for (final shadow in shadows) {
        if (shadow.color.a == 0) continue;
        canvas.drawRRect(shape.shift(shadow.offset).inflate(shadow.spreadRadius), shadow.toPaint());
      }
      canvas.restore();
    }
    final fill = Paint()..color = color ?? colors.card;
    if (mine) {
      // 渐变已带透明度，画笔不能再乘一次 alpha。
      fill
        ..color = const Color(0xffffffff)
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, height), [colors['surface.mine-top'], colors.mine]);
    }
    canvas.drawRRect(shape, fill);
    if (mine) {
      canvas.drawDRRect(shape, shape.deflate(1), Paint()..color = colors['border.mine']);
    } else {
      canvas.drawDRRect(shape.inflate(1), shape, Paint()..color = colors['border.card']);
    }
    final highlight = colors[mine ? 'border.mine-top' : 'border.card-top'];
    if (first && highlight.a > 0) {
      canvas
        ..clipRRect(shape)
        ..drawPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(shape.outerRect.inflate(1))
            ..addRRect(shape.shift(const Offset(0, 1))),
          Paint()..color = highlight,
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(CardPainter old) =>
      old.colors != colors ||
      old.radius != radius ||
      old.color != color ||
      old.mine != mine ||
      old.lift != lift ||
      old.first != first ||
      old.last != last;
}
