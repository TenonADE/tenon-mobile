import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/place_icon.dart';

void main() {
  test('以前能选的图标名都有图片', () {
    const names = [
      ...['code', 'terminal', 'globe', 'phone', 'desktop', 'server', 'database', 'cube', 'cloud', 'chart', 'shield'],
      ...['wrench', 'book', 'document', 'palette', 'camera', 'music', 'game', 'shop', 'flask', 'lightbulb', 'rocket'],
      ...['heart', 'house', 'laptop', 'mini-pc'],
    ];
    for (final name in names) {
      expect(File(ObjectIcons.asset(name)).existsSync(), isTrue, reason: name);
    }
  });
}
