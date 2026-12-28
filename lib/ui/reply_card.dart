import 'package:material_ui/material_ui.dart';

import 'card.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 背景上的卡片，用在回复和等用户处理的事上，左下收成小角。
///
/// 一轮回复在列表里是好几行，每行画卡片的一段，[first] 和 [last] 是这张卡片的首尾，中间的上下相接。
class ReplyCard extends StatelessWidget {
  const ReplyCard({required this.padding, required this.child, super.key, this.first = true, this.last = true});

  final bool first;
  final bool last;
  final EdgeInsets padding;
  final Widget child;

  static final _radius = TenonRadius.lg.copyWith(bottomLeft: const Radius.circular(RadiusTokens.radiusSm));

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: CardPainter(context.colors, radius: _radius, first: first, last: last),
    // 里面按下时的底色画在卡片上面。留白放在里面，点在留白上也能算到靠边的链接标签。
    child: Material(
      type: MaterialType.transparency,
      child: Padding(padding: padding, child: child),
    ),
  );
}
