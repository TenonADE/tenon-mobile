import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/project_face.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

void main() {
  Project project(String path, {String name = '改过的名字', String? color}) =>
      Project(id: 'p', deviceId: 'host', name: name, path: path, color: color);

  test('背景色按文件夹名分配，各端一致，和显示名无关', () {
    const expected = {'tenon': 'olive', 'daemon': 'indigo', 'desktop': 'olive', 'mobile': 'violet', 'relay': 'blue'};
    for (final MapEntry(key: folder, value: color) in expected.entries) {
      expect(faceColor(project('/Users/me/$folder')), color, reason: folder);
    }
    expect(faceColor(project('/Users/me/relay/')), 'blue');
    expect(faceColor(project(r'C:\work\relay')), 'blue');
  });

  test('手选的渐变覆盖目录配色，清除时恢复自动分配', () {
    const p = Project(id: 'p', deviceId: 'host', name: '项目', path: '/relay', letterColor: ProjectLetterColor.violet);
    expect(faceColor(p), 'violet');
    expect(folderColor(p.path), ProjectLetterColor.blue);
    expect(imageFill(null).a, 0);
    expect(imageFill(ProjectImageBackground.light), isNot(imageFill(ProjectImageBackground.dark)));
  });

  test('亮暗描边使用独立参数，正八边形在各档尺寸下保持八边相等', () {
    final light = TenonColors.light.avatarOutline;
    final dark = TenonColors.dark.avatarOutline;
    expect(light.width, 0.25);
    expect(light.color.a, closeTo(0.05, 1e-6));
    expect(dark.width, 0.5);
    expect(dark.color.a, closeTo(0.10, 1e-6));
    for (final size in [30.0, 34.0, 36.0, 40.0, 92.0]) {
      for (final width in [0.0, light.width, dark.width]) {
        final rect = Rect.fromLTWH(0, 0, size, size).deflate(width / 2);
        final points = octagonPoints(rect);
        expect(points, hasLength(8));
        expect(points[0].dy, rect.top);
        expect(points[1].dy, rect.top);
        final side = rect.width * math.tan(math.pi / 8);
        for (var i = 0; i < points.length; i++) {
          final offset = points[i] - rect.center;
          expect(math.max(offset.dx.abs(), offset.dy.abs()), closeTo(rect.width / 2, 1e-6));
          expect((points[i] - points[(i + 1) % points.length]).distance, closeTo(side, 1e-6));
        }
      }
    }
  });

  test('固定来源消失用首字母，推荐未命中用文件夹，能用的固定图标仍优先', () {
    Project pinned(String source, {DisplayIcon? icon}) =>
        Project(id: 'p', deviceId: 'host', name: 'tenon', path: '/tenon', avatarSource: source, icon: icon);
    expect(showProjectInitials(pinned('desktop/icon.png')), isTrue);
    expect(showProjectInitials(pinned('stack-python')), isTrue);
    expect(showProjectInitials(pinned('stack-python', icon: const BuiltinIcon(name: 'stack-python'))), isFalse);
    expect(showProjectInitials(pinned('auto')), isFalse);
    expect(showProjectInitials(project('/tenon')), isFalse);
  });

  test('以前选过的颜色不用', () {
    expect(faceColor(project('/relay', color: 'pink')), 'blue');
  });

  test('字母取名称最后一段的前两个，中文取第一个字', () {
    const expected = {
      'tenon-desktop': 'De',
      'tenon': 'Te',
      'my_app.web': 'We',
      'NEW-APP': 'Ap',
      'web-𠮷野': '𠮷',
      'x': 'X',
      '周报': '周',
      'tenon-天气': '天',
      'app-': 'Ap',
      '--': '--',
    };
    for (final MapEntry(key: name, value: letters) in expected.entries) {
      expect(faceLetters(name), letters, reason: name);
    }
  });
}
