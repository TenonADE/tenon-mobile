import 'package:material_ui/material_ui.dart';

import 'line_icon.dart';

/// 展开和收起的时长，系统设置减少动态效果时直接切换。
Duration foldTime(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180);

const foldCurve = Curves.easeOutCubic;

/// 用高度展开或收起一段内容，收起后不建里面的控件。第一次出现时不动，[appear] 为 true 时从另一种状态动过来。
class Fold extends StatefulWidget {
  const Fold({required this.open, required this.builder, super.key, this.appear = false, this.onEnd});

  final bool open;
  final WidgetBuilder builder;
  final bool appear;
  final VoidCallback? onEnd;

  @override
  State<Fold> createState() => _FoldState();
}

class _FoldState extends State<Fold> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, value: widget.open != widget.appear ? 1 : 0)
    ..addStatusListener((status) {
      if (!status.isAnimating) widget.onEnd?.call();
    });
  late final _height = CurvedAnimation(parent: _controller, curve: foldCurve, reverseCurve: foldCurve.flipped);
  late bool _moved = !widget.appear;

  void _move() {
    _controller.duration = foldTime(context);
    widget.open ? _controller.forward() : _controller.reverse();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_moved) return;
    _moved = true;
    _move();
  }

  @override
  void didUpdateWidget(Fold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open != oldWidget.open) _move();
  }

  @override
  void dispose() {
    _height.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: widget.open || !_controller.isDismissed ? widget.builder(context) : null,
    builder: (context, child) {
      if (!widget.open && _controller.isDismissed) return const SizedBox.shrink();
      return ClipRect(
        clipBehavior: _controller.isCompleted ? Clip.none : Clip.hardEdge,
        child: Align(
          alignment: Alignment.topLeft,
          heightFactor: _height.value,
          child: IgnorePointer(
            ignoring: !widget.open,
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
      );
    },
  );
}

/// 展开箭头，收起时朝右，展开时转到朝下。[flip] 用在上下翻的按钮上，收起时朝下，展开时朝上。
class FoldCaret extends StatelessWidget {
  const FoldCaret(this.open, {required this.size, super.key, this.color, this.flip = false});

  final bool open;
  final double size;
  final Color? color;
  final bool flip;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: !open
        ? 0
        : flip
        ? 0.5
        : 0.25,
    duration: foldTime(context),
    curve: foldCurve,
    child: LineIcon(flip ? LineIcons.caretDown : LineIcons.caretRight, size: size, color: color),
  );
}
