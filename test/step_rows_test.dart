import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/step_rows.dart';

void main() {
  test('步骤详情里的路径按会话目录、工作树和远端主目录缩短', () {
    const root = '/Users/alice/dev/app';
    expect(displayPath('$root/lib/a.dart', root), 'lib/a.dart');
    const task = '$root-tasks/fix';
    expect(displayPath('$task/mobile/lib/a.dart', root), 'mobile/lib/a.dart');
    expect(displayPath('$task/mobile/lib/a.dart', '$task/root'), 'mobile/lib/a.dart');
    expect(displayPath('/Users/bob/dev/lib/a.dart', root, line: 7), '~/dev/lib/a.dart:7');
    expect(displayPath('/home/remote/a', root), '~/a');
    expect(displayPath('/var/lib/a', root), '/var/lib/a');
    expect(displayPath(r'C:\Users\sam\file.txt', root), '~/file.txt');
    expect(displayPath(r'C:\repo\lib\a.dart', 'c:/repo/'), 'lib/a.dart');
  });
}
