import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // kIsWeb 在这里恒为 false，只能核对源码。漏了的输入框在 iOS 网页版会让页面放大。
  test('输入框的字号都经过 sizes.input', () {
    var fields = 0;
    for (final file in Directory('lib/ui').listSync().whereType<File>()) {
      final text = file.readAsStringSync();
      final count = RegExp(r'\bText(Form)?Field\(').allMatches(text).length;
      expect('sizes.input('.allMatches(text).length, count, reason: file.path);
      fields += count;
    }
    expect(fields, greaterThan(0));
  });
}
