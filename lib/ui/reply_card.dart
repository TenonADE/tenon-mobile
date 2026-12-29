import 'package:material_ui/material_ui.dart';

import 'card.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 一轮回复在列表里是好几行，每行画卡片的一段。来源和待处理的事始终有卡片。
class ReplyCard extends StatelessWidget {
  const ReplyCard({
    required this.padding,
    required this.child,
    super.key,
    this.reply = false,
    this.first = true,
    this.last = true,
  });

  final bool reply;
  final bool first;
  final bool last;
  final EdgeInsets padding;
  final Widget child;

  static final _radius = TenonRadius.lg.copyWith(bottomLeft: const Radius.circular(RadiusTokens.radiusSm));

  @override
  Widget build(BuildContext context) {
    final flat = reply && !context.colors.replyCards;
    return _ReplyStyle(
      flat: flat,
      child: CustomPaint(
        painter: flat ? null : CardPainter(context.colors, radius: _radius, first: first, last: last),
        child: Material(
          type: MaterialType.transparency,
          // 平铺时只保留段落之间的间距。
          child: Padding(
            padding: flat ? EdgeInsets.only(top: first ? 0 : padding.top, bottom: last ? 0 : padding.bottom) : padding,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 代码、委派等小块也用在审批和其他页面里，只有直接铺在背景上的回复需要换底。
class _ReplyStyle extends InheritedWidget {
  const _ReplyStyle({required this.flat, required super.child});

  final bool flat;

  @override
  bool updateShouldNotify(_ReplyStyle oldWidget) => flat != oldWidget.flat;
}

BoxDecoration replyBlock(BuildContext context, {bool field = false, bool first = true, bool last = true}) {
  final colors = context.colors;
  final flat = context.dependOnInheritedWidgetOfExactType<_ReplyStyle>()?.flat ?? false;
  final edge = BorderSide(color: colors.borderSubtle);
  return BoxDecoration(
    color: flat
        ? colors['surface.block']
        : field
        ? colors.field
        : colors.code,
    borderRadius: BorderRadius.vertical(
      top: first ? TenonRadius.md.topLeft : Radius.zero,
      bottom: last ? TenonRadius.md.bottomLeft : Radius.zero,
    ),
    border: flat
        ? Border(left: edge, right: edge, top: first ? edge : BorderSide.none, bottom: last ? edge : BorderSide.none)
        : null,
  );
}

class ReplyBlock extends StatelessWidget {
  const ReplyBlock({required this.child, super.key, this.field = false, this.first = true, this.last = true});

  final Widget child;
  final bool field;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final decoration = replyBlock(context, field: field, first: first, last: last);
    return DecoratedBox(
      decoration: decoration,
      child: Material(
        type: MaterialType.transparency,
        borderRadius: decoration.borderRadius,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}
