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

  /// 内容多出来的高度不够把顶栏让开时，顶栏一直显示，内容排在它下面。
  static bool fits(double content, double height, double bar) => content < height + bar * 2;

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

  void reset() {
    shown = docked = true;
    moving = false;
    _y = _from = 0;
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
