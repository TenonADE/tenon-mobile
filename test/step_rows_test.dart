import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/ui/step_rows.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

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

  test('收起时按改、运行、看、其他合并，同一文件只算一次，失败的编辑不算', () {
    var id = 0;
    ToolItem tool(String kind, {String title = 'x', String status = 'completed', String? path, bool diff = false}) =>
        ToolItem.fromJson({
          'type': 'tool',
          'id': '${id++}',
          'turnId': 't',
          'status': status,
          'kind': kind,
          'title': title,
          'rawInput': null,
          'locations': [
            if (path != null) {'path': path},
          ],
          'content': [
            if (diff)
              {'type': 'diff', 'path': path, 'hunks': <Object>[], 'additions': 2, 'deletions': 1, 'truncated': false},
          ],
        });
    final groups = stepGroups(lookupStrings(const Locale('zh')), [
      tool('read', path: 'a'),
      tool('read', path: 'a'),
      tool('read'),
      tool('search'),
      tool('fetch'),
      tool('other', title: 'mcp__tenon__delegate'),
      tool('other', title: 'mcp__tenon__delegate'),
      tool('switch_mode'),
      tool('think'),
      tool('execute'),
      tool('execute', status: 'failed'),
      tool('execute', status: 'running'),
      tool('edit', path: 'lib/a.dart', diff: true),
      tool('edit', path: 'lib/a.dart', diff: true),
      tool('edit', path: 'lib/b.dart', status: 'failed', diff: true),
      tool('delete', path: 'lib/c.dart'),
    ]);
    expect(
      [for (final group in groups) (group.action, group.count, group.text)],
      [
        (StepAction.edit, 2, '编辑了 a.dart · 删除了 c.dart'),
        (StepAction.execute, 2, '运行了 2 条命令'),
        (StepAction.read, 4, '读取了 2 个文件 · 搜索了 1 次 · 打开了 1 个网页'),
        (StepAction.other, 4, '委派任务 2 次 · 调用了 2 次其他工具'),
      ],
    );
    expect(groups.first.diffs, hasLength(2));
  });
}
