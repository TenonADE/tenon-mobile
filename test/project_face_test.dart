import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/project_face.dart';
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
