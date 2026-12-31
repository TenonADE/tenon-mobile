import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';

/// 列表会预建屏幕外的消息。图片首次进入视口后停止监听，失败由用户点按重试。
mixin LoadWhenVisible<T extends StatefulWidget> on State<T> {
  ScrollNotificationObserverState? _observer;
  ScrollPosition? _scroll;
  VoidCallback? _onVisible;

  void loadWhenVisible(VoidCallback callback) {
    _onVisible = callback;
    _stopListening();
    _scroll = Scrollable.maybeOf(context)?.position;
    _scroll?.addListener(_schedule);
    _observer = ScrollNotificationObserver.maybeOf(context);
    _observer?.addListener(_onMetrics);
    _schedule();
  }

  // 占位变矮时滚动位置可能没变。Flutter 会在排版后把尺寸通知转成没有位移的更新。
  void _onMetrics(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification &&
        notification.scrollDelta == null &&
        notification.context == _scroll?.context.notificationContext) {
      _checkVisible();
    }
  }

  void _stopListening() {
    _scroll?.removeListener(_schedule);
    _observer?.removeListener(_onMetrics);
    _scroll = null;
    _observer = null;
  }

  void _schedule() => WidgetsBinding.instance.addPostFrameCallback((_) => _checkVisible());

  void _checkVisible() {
    if (!mounted || _onVisible == null) return;
    final box = context.findRenderObject()! as RenderBox;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport != null) {
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top >= viewport.paintBounds.height || top + box.size.height <= 0) return;
    }
    _stopListening();
    final callback = _onVisible!;
    _onVisible = null;
    callback();
  }

  @override
  void dispose() {
    _stopListening();
    super.dispose();
  }
}
