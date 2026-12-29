import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'line_icon.dart';
import 'theme.dart';

/// 进行中的几种状态，各有自己的颜色。[stale] 是电脑断开，看不到进展。
enum RunState { thinking, tool, agent, waiting, stale }

/// 进行中的标记：一对榫卯轮流亮两次，再转一圈。等用户处理或看不到进展时分开停着。
class RunMark extends StatefulWidget {
  const RunMark(this.state, {super.key});

  final RunState state;

  static const size = 16.0;

  @override
  State<RunMark> createState() => _RunMarkState();
}

class _RunMarkState extends State<RunMark> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this);

  void _play() {
    _controller.duration = Duration(milliseconds: widget.state == RunState.waiting ? 1800 : 3000);
    // 系统里关了动画时不动。
    widget.state == RunState.stale || MediaQuery.disableAnimationsOf(context)
        ? _controller.reset()
        : _controller.repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _play();
  }

  @override
  void didUpdateWidget(RunMark old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) _play();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return RepaintBoundary(
      child: CustomPaint(
        size: const Size.square(RunMark.size),
        painter: _RunPainter(
          _controller,
          apart: widget.state == RunState.waiting || widget.state == RunState.stale,
          color: switch (widget.state) {
            RunState.thinking => colors.running,
            RunState.tool => colors.tool,
            RunState.agent => colors.background,
            RunState.waiting => colors.waitingDot,
            RunState.stale => colors.textTertiary,
          },
        ),
      ),
    );
  }
}

class _RunPainter extends CustomPainter {
  _RunPainter(this.progress, {required this.apart, required this.color}) : super(repaint: progress);

  final Animation<double> progress;
  final bool apart;
  final Color color;

  static final _left = svgPath(
    'M3.6 3H6v3.2h3.1a.6.6 0 0 1 .6.6v2.4a.6.6 0 0 1-.6.6H6V13H3.6a1.2 1.2 0 0 1-1.2-1.2V4.2A1.2 1.2 0 0 1 3.6 3z',
  );
  static final _right = svgPath(
    'M7.1 3h5.3a1.2 1.2 0 0 1 1.2 1.2v7.6a1.2 1.2 0 0 1-1.2 1.2H7.1v-2.1h3.1a.7.7 0 0 0 .7-.7V5.8a.7.7 0 0 0-.7-.7H7.1z',
  );

  static TweenSequence<double> _fade(List<(double, double)> stops) => TweenSequence([
    for (final (index, (at, value)) in stops.indexed.skip(1))
      TweenSequenceItem(
        tween: Tween(begin: stops[index - 1].$2, end: value).chain(CurveTween(curve: Curves.easeInOut)),
        weight: at - stops[index - 1].$1,
      ),
  ]);

  static final _leftGlow = _fade(const [(0, 1), (13, .3), (26, 1), (39, .3), (52, 1), (100, 1)]);
  static final _rightGlow = _fade(const [(0, .3), (13, 1), (26, .3), (39, 1), (54, 1), (88, 1), (100, .3)]);
  static const _turn = Interval(.52, .88, curve: Cubic(.6, 0, .2, 1));

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    void draw(Path path, double x, double opacity) =>
        canvas.drawPath(path.shift(Offset(x, 0)), Paint()..color = color.withValues(alpha: color.a * opacity));
    canvas.scale(size.width / 16);
    if (apart) {
      final glow = .725 + .275 * cos(t * 2 * pi);
      draw(_left, -2.4, glow);
      draw(_right, 2.4, glow * .6);
      return;
    }
    canvas
      ..translate(8, 8)
      ..rotate(_turn.transform(t) * 2 * pi)
      ..translate(-8, -8);
    draw(_left, 0, _leftGlow.transform(t));
    draw(_right, 0, _rightGlow.transform(t));
  }

  @override
  bool shouldRepaint(_RunPainter old) => old.apart != apart || old.color != color;
}
