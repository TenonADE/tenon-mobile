import 'dart:typed_data';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'avatar_set.dart';
import 'project_face.dart';
import 'theme.dart';

/// Domo 的头像。内置形象按状态有动画，上传的图片不动，用角上的点表示状态。
///
/// 状态对读屏不可见，旁边要另外写明。
class DomoAvatar extends StatelessWidget {
  const DomoAvatar(this.avatar, {required this.id, required this.mood, required this.size, super.key, this.image});

  /// 没设时用默认形象。
  final Avatar? avatar;

  /// 会话 ID，用来错开几个头像的相位。
  final String id;
  final AvatarMood mood;

  /// 上传的图片。没读到时为 null，显示默认形象。
  final Uint8List? image;

  final double size;

  @override
  Widget build(BuildContext context) {
    final builtin = switch (avatar) {
      final BuiltinIcon icon => icon,
      _ => null,
    };
    final figure = FutureBuilder(
      future: AvatarSet.load(DefaultAssetBundle.of(context)),
      builder: (context, set) => switch (set.data) {
        null => SizedBox.square(dimension: size),
        final all => _Figure(all, all.figure(builtin?.name), color: builtin?.color, id: id, mood: mood, size: size),
      },
    );
    final image = this.image;
    if (image == null) return figure;
    final colors = context.colors;
    final dot = switch (mood) {
      AvatarMood.idle => null,
      AvatarMood.working => colors.running,
      AvatarMood.needs => colors.waitingDot,
      AvatarMood.error => colors.error,
    };
    return Image.memory(
      image,
      width: size,
      height: size,
      fit: BoxFit.cover,
      cacheWidth: _pixels(context, size),
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => figure,
      frameBuilder: (_, picture, frame, ready) => !ready && frame == null
          ? figure
          : Stack(
              clipBehavior: Clip.none,
              children: [
                if (dot == null)
                  ClipOval(child: picture)
                else ...[
                  ClipPath(
                    clipper: CornerCut(Offset(size - 3.5, size - 3.5), 6.5),
                    child: ClipOval(child: picture),
                  ),
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  static int _pixels(BuildContext context, double size) => (size * MediaQuery.devicePixelRatioOf(context)).ceil();
}

/// 内置形象。圆形的底不动，图层按状态动。
class _Figure extends StatefulWidget {
  const _Figure(this.all, this.figure, {required this.color, required this.id, required this.mood, required this.size});

  final AvatarSet all;
  final AvatarFigure figure;
  final String? color;
  final String id;
  final AvatarMood mood;
  final double size;

  @override
  State<_Figure> createState() => _FigureState();
}

class _FigureState extends State<_Figure> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _repaint = _Repaint();
  bool _still = false;

  /// 上次要求重绘之后画过。
  bool _painted = false;

  /// 进入出错状态的时间。一出现就是出错的不算。
  Duration? _failedAt;

  /// 动作进行到哪里，静止时为 null。
  ///
  /// 按全局时间算，重建后接着原来的位置，不会重新起跳。
  double? get _progress {
    final duration = widget.all.duration(widget.mood);
    if (_still || duration == null) return null;
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    if (widget.mood != AvatarMood.error) {
      return (now.inMicroseconds / duration.inMicroseconds + widget.id.hashCode % 997 / 997) % 1;
    }
    final elapsed = now - (_failedAt ?? Duration.zero);
    return _failedAt == null || elapsed >= duration ? null : elapsed.inMicroseconds / duration.inMicroseconds;
  }

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
  }

  @override
  void didUpdateWidget(_Figure old) {
    super.didUpdateWidget(old);
    if (widget.mood != old.mood) {
      _failedAt = widget.mood == AvatarMood.error ? SchedulerBinding.instance.currentFrameTimeStamp : null;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  void _tick(Duration _) {
    // 上一帧没画出来就是在屏幕外。重绘的标记还留着，回到屏幕上会再画，由 [_paint] 接着动。
    final visible = _painted;
    if (!visible || _progress == null) _ticker.stop();
    if (!visible) return;
    _painted = false;
    _repaint();
  }

  void _paint(FlowPaintingContext context) {
    final _Figure(:all, :figure, :mood) = widget;
    final progress = _progress;
    _painted = true;
    if (progress != null && !_ticker.isActive) _ticker.start();
    final pose = all.pose(figure, mood, progress ?? 0, context.size.width);
    for (final (index, layer) in mood.layers.indexed) {
      context.paintChild(all.layers.indexOf(layer), transform: pose[index]);
    }
  }

  @override
  Widget build(BuildContext context) {
    _still = MediaQuery.disableAnimationsOf(context);
    final _Figure(:all, :figure, :color, :mood, :size) = widget;
    return RepaintBoundary(
      child: ClipOval(
        child: ColoredBox(
          color: all.background(figure, color, Theme.of(context).brightness),
          child: SizedBox.square(
            dimension: size,
            child: Padding(
              padding: EdgeInsets.all(size * (1 - all.scale) / 2),
              child: Flow.unwrapped(
                clipBehavior: Clip.none,
                delegate: _Layers(this, figure, mood, still: _still),
                // 各状态的图层都先备好，换状态时不会闪一下。
                children: [
                  for (final layer in all.layers)
                    Image.asset(
                      figure.asset(layer),
                      cacheWidth: DomoAvatar._pixels(context, size * all.scale),
                      excludeFromSemantics: true,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Repaint extends ChangeNotifier {
  void call() => notifyListeners();
}

/// 每一帧只重绘，不重建。
class _Layers extends FlowDelegate {
  _Layers(this.state, this.figure, this.mood, {required this.still}) : super(repaint: state._repaint);

  final _FigureState state;
  final AvatarFigure figure;
  final AvatarMood mood;
  final bool still;

  @override
  void paintChildren(FlowPaintingContext context) => state._paint(context);

  @override
  bool shouldRepaint(_Layers old) => old.figure != figure || old.mood != mood || old.still != still;
}
