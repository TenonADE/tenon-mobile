import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// 防误点：刚出现或刚移动后的 [_settle] 内不接手指，免得正要点别处时点中它。
///
/// 每一帧排版后核对在屏幕上的位置，滚动、弹层滑出、上下增减内容、键盘弹出都算移动。读屏和键盘操作不受影响。
class Steady extends SingleChildRenderObjectWidget {
  const Steady({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSteady();
}

class _RenderSteady extends RenderProxyBox {
  static const _settle = Duration(milliseconds: 300);

  /// 上一帧在屏幕上的位置，还没显示过时为 null。
  Rect? _seen;
  Timer? _settling;
  bool _watching = false;

  void _watch(Duration _) {
    _watching = attached;
    if (!attached) return;
    // 被别的页盖着时可能还没排版。
    final bounds = hasSize ? localToGlobal(Offset.zero) & size : null;
    if (bounds != _seen) {
      _seen = bounds;
      _settling?.cancel();
      _settling = Timer(_settle, () {});
    }
    SchedulerBinding.instance.addPostFrameCallback(_watch);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    if (_watching) return;
    _watching = true;
    SchedulerBinding.instance.addPostFrameCallback(_watch);
  }

  @override
  void dispose() {
    _settling?.cancel();
    super.dispose();
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (_seen != null && !_settling!.isActive) return super.hitTest(result, position: position);
    if (!size.contains(position)) return false;
    // 自己接住，不落到后面的东西上。列表仍能滚动。
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}
