import 'package:material_ui/material_ui.dart';

import 'line_icon.dart';
import 'theme.dart';

typedef SwipeAction = ({LineIconData icon, String label, bool primary, VoidCallback onTap});

/// 向左滑出按钮的一行。[opened] 记着整个列表里滑开的那一行，同一时间只有一行。
class SwipeActions extends StatefulWidget {
  const SwipeActions({required this.id, required this.opened, required this.actions, required this.child, super.key});

  final String id;
  final ValueNotifier<String?> opened;
  final List<SwipeAction> actions;
  final Widget child;

  @override
  State<SwipeActions> createState() => _SwipeActionsState();
}

class _SwipeActionsState extends State<SwipeActions> with SingleTickerProviderStateMixin {
  static const _actionWidth = 76.0;

  late final _slide = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));

  double get _width => _actionWidth * widget.actions.length;

  @override
  void initState() {
    super.initState();
    widget.opened.addListener(_onOpened);
  }

  @override
  void dispose() {
    widget.opened.removeListener(_onOpened);
    _slide.dispose();
    super.dispose();
  }

  void _onOpened() {
    if (widget.opened.value != widget.id) _slide.reverse();
  }

  void _close() {
    if (widget.opened.value == widget.id) widget.opened.value = null;
  }

  void _settle(DragEndDetails details) {
    final speed = details.primaryVelocity ?? 0;
    if (speed.abs() > 300 ? speed < 0 : _slide.value > 0.5) {
      widget.opened.value = widget.id;
      _slide.forward();
    } else {
      _close();
      _slide.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return GestureDetector(
      onHorizontalDragStart: (_) => widget.opened.value = widget.id,
      onHorizontalDragUpdate: (details) => _slide.value -= details.primaryDelta! / _width,
      onHorizontalDragEnd: _settle,
      child: AnimatedBuilder(
        animation: _slide,
        builder: (context, child) => ClipRect(
          child: Stack(
            children: [
              if (_slide.value > 0)
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  // 行没有底色，按钮只露出已经滑开的部分。
                  width: _width * _slide.value,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.centerRight,
                      minWidth: _width,
                      maxWidth: _width,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [for (final action in widget.actions) Expanded(child: _button(colors, action))],
                      ),
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(-_width * _slide.value, 0),
                // 滑开时点这一行只收起。
                child: GestureDetector(
                  onTap: _slide.value > 0 ? _close : null,
                  child: AbsorbPointer(absorbing: _slide.value > 0, child: child),
                ),
              ),
            ],
          ),
        ),
        child: Material(type: MaterialType.transparency, child: widget.child),
      ),
    );
  }

  Widget _button(TenonColors colors, SwipeAction action) {
    final color = action.primary ? colors.accentText : colors.raised;
    return Material(
      color: action.primary ? colors.accent : colors.interrupted,
      child: InkWell(
        onTap: () {
          _close();
          action.onTap();
        },
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LineIcon(action.icon, size: context.sizes.icon, color: color),
                Text(action.label, style: context.sizes.meta(color)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
