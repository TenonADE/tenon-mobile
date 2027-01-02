import 'dart:math';

/// 产物页顶栏什么时候收起。网页只上报滚动到哪里，位置单位和 [bar] 相同。
class BarReveal {
  bool shown = true;

  /// 内容停在顶栏下面，不被它盖住。只有收起和回到顶部时才移动内容。
  bool docked = true;

  /// 内容正在移动。手指按着时网页会跟着补一段滚动，等停下再判断，否则会来回抖动。
  bool moving = false;
  double _y = 0;
  double _from = 0;

  /// 返回显示有没有变。
  bool scroll(double y, double bar) {
    _y = y;
    return !moving && _update(bar);
  }

  /// 内容停下后调用。移动期间回到了顶部时再展开。
  bool settle(double bar) {
    moving = false;
    _from = _y;
    return _update(bar);
  }

  /// 已经滑到 [y] 时顶栏盖在内容上，不把内容往下推，否则停在末尾时底部会落在屏幕外。
  void reset([double y = 0, double bar = 0]) {
    shown = true;
    docked = y <= bar + 12;
    moving = false;
    _y = _from = y;
  }

  bool _update(double bar) {
    if (_y <= 0) {
      _from = 0;
      if (docked) return false;
      shown = docked = moving = true;
      return true;
    }
    _from = shown ? min(_from, _y) : max(_from, _y);
    // 收起时手指下的内容会往回补一个顶栏的高度，留出余量，不会又到顶部。
    if (shown ? _y - _from < 8 || _y <= bar + 12 : _from - _y < 16) return false;
    _from = _y;
    shown = !shown;
    if (!shown && docked) {
      docked = false;
      moving = true;
    }
    return true;
  }
}

/// 网页按现在的缩放够不够长。够长时铺满整个高度，顶栏可以收起，否则排在顶栏下面。
/// 手指都离开、缩放停下后才判断，手势中途不换。
class PageLength {
  PageLength({this.long = true});

  bool long;
  final _fingers = <int>{};
  double? _last;
  int _left = 0;

  bool get touched => _fingers.isNotEmpty;

  /// 还要接着量。
  bool get pending => _left > 0 && !touched;

  void down(int pointer) => _fingers.add(pointer);
  void up(int pointer) => _fingers.remove(pointer);

  /// 重新量一轮。内容一直在变时量 12 次就停，不采用。
  void restart() {
    _last = null;
    _left = 12;
  }

  /// 连续两次量到一样高才采用，返回长短有没有变。[height] 是铺满时的高度，量不到时 [content] 为 null。
  bool sample(double? content, double height, double bar) {
    if (!pending) return false;
    _left--;
    final stable = content != null && content == _last;
    _last = content;
    if (!stable) return false;
    _left = 0;
    // 变短要少于多出两个顶栏，变长要多出三个。网页高度跟着变，内容高度也会变一点，不能来回换。
    final next = content >= height + bar * (long ? 2 : 3);
    if (next == long) return false;
    long = next;
    return true;
  }
}
