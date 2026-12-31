import 'dart:convert';

import 'package:tenon_protocol/tenon_protocol.dart';

class CanvasPager {
  List<CanvasPage> _pages = const [];
  int _index = 0;

  CanvasPage? get current => _pages.isEmpty ? null : _pages[_index];
  int get number => _index + 1;
  int get count => _pages.length;
  bool get hasPrevious => _index > 0 && _pages.isNotEmpty;
  bool get hasNext => number < count;

  // 重读清单时先收起翻页栏，刷新保留位置，换版本才回到开头。
  void clear({bool reset = false}) {
    _pages = const [];
    if (reset) _index = 0;
  }

  void load(List<int> bytes) {
    _pages = CanvasLayout.fromJson(jsonDecode(utf8.decode(bytes))).pages;
    _index = _index.clamp(0, count - 1);
  }

  bool move(int delta) {
    final next = _index + delta;
    if (next < 0 || next >= count || next == _index) return false;
    _index = next;
    return true;
  }
}
