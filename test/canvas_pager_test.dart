import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/canvas_pager.dart';

const home = {'title': '首页', 'path': 'home.html'};
const detail = {'title': '详情', 'path': 'mobile/detail.htm'};

List<int> layout(List<Object> pages) => utf8.encode(jsonEncode({'version': 1, 'pages': pages}));

void main() {
  test('按清单顺序翻页，坐标不影响顺序，首尾不循环', () {
    final pager = CanvasPager()
      ..load(
        layout([
          {...home, 'x': 800, 'y': -10},
          {...detail, 'x': 0, 'y': 0},
        ]),
      );
    expect(pager.current!.title, '首页');
    expect(pager.count, 2);
    expect(pager.number, 1);
    expect(pager.hasPrevious, isFalse);
    expect(pager.move(-1), isFalse);
    expect(pager.hasNext, isTrue);
    expect(pager.move(1), isTrue);
    expect(pager.current!.path, 'mobile/detail.htm');
    expect(pager.number, 2);
    expect(pager.hasNext, isFalse);
    expect(pager.move(1), isFalse);
    expect(pager.hasPrevious, isTrue);
    expect(pager.move(-1), isTrue);
    expect(pager.current!.title, '首页');
  });

  test('单张画布不能翻页', () {
    final pager = CanvasPager()..load(layout([home]));
    expect(pager.count, 1);
    expect(pager.hasPrevious, isFalse);
    expect(pager.hasNext, isFalse);
    expect(pager.move(-1), isFalse);
    expect(pager.move(1), isFalse);
  });

  test('重读期间不能翻页，刷新和切换主题保留位置，换版本回到第一张', () {
    final bytes = layout([home, detail]);
    final pager = CanvasPager()..load(bytes);
    pager.move(1);
    pager.clear();
    expect(pager.current, isNull);
    expect(pager.move(-1), isFalse);
    pager.load(bytes);
    expect(pager.number, 2);
    pager.clear(reset: true);
    pager.load(bytes);
    expect(pager.number, 1);
  });

  test('拒绝无效 UTF-8、JSON 和协议字段', () {
    for (final bytes in [
      [0xff],
      utf8.encode('{'),
      layout([]),
      layout([
        {...home, 'width': 159},
      ]),
      layout([
        {...home, 'extra': true},
      ]),
      layout([
        {...home, 'path': '../home.html'},
      ]),
    ]) {
      final pager = CanvasPager();
      expect(() => pager.load(bytes), throwsFormatException);
      expect(pager.current, isNull);
    }
  });
}
