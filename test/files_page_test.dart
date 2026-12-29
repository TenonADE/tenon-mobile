import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/file_paths.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

const _path = '/tenon/src/main.ts';
const _diff = DiffContent(
  path: _path,
  oldText: 'a',
  newText: 'b',
  hunks: [],
  additions: 1,
  deletions: 1,
  truncated: false,
);
ToolItem edit(ToolKind kind) => ToolItem(
  id: 'edit',
  turnId: 't',
  status: ItemStatus.completed,
  kind: kind,
  title: 'edit',
  locations: const [ToolLocation(path: _path, line: 8)],
  content: const [_diff],
  rawInput: null,
);

void main() {
  test('文件页只执行匹配哈希的脚本，图片仅限本地 blob', () {
    final html = File('assets/files.html').readAsStringSync();
    final script = RegExp('<script>(.*?)</script>', dotAll: true).allMatches(html).single[1]!;
    expect(html, contains("script-src 'sha256-${base64.encode(sha256.convert(utf8.encode(script)).bytes)}';"));
    for (final name in ['default-src', 'connect-src', 'base-uri', 'form-action']) {
      expect(html, contains("$name 'none'"));
    }
    expect(html, contains('img-src blob:;'));
  });

  test('正文链接只认当前目录，步骤还可传同仓库的原路径', () {
    for (final suffix in [':8', ':8:5', ':8-10', '#L8', '#L8-L11']) {
      expect(linkedFile('file://localhost/tenon/a%20b.dart$suffix', '/tenon')?.toJson(), {
        'type': 'file',
        'path': 'a b.dart',
        'line': 8,
      });
    }
    expect(linkedFile('./src/main.ts', '/tenon')?.path, 'src/main.ts');
    for (final path in [
      '../x.ts',
      '/tenon2/a.ts',
      '/tenon-tasks/feat/src/a.ts',
      '%2e%2e/a.ts',
      'example.org/a.ts',
      'https://example.com/a.ts',
      'javascript:a.ts',
      'file://other/tenon/a.ts',
      'foo/',
      'a.ts?x.ts',
    ]) {
      expect(linkedFile(path, '/tenon'), isNull, reason: path);
    }
    expect(workspaceFile('/tenon-tasks/feat/src/main.ts', ['/tenon']), isTrue);
    expect(workspaceFile('/tree/src/main.ts', ['/tenon', '/tree']), isTrue);
    expect(workspaceFile('/tree/src/main.ts', ['/tenon']), isFalse);
    expect(workspaceFile('/tenon/../other.ts', ['/tenon']), isFalse);
    expect(workspaceFile(r'C:\TENON\a.ts', ['c:/tenon']), isTrue);
  });

  const target = PluginFileLink(path: _path, line: 8);
  test('只开放目录、查找和读取，绝对路径限 App 指定的文件', () {
    for (final payload in <Map<String, Object?>>[
      {'type': 'list', 'path': ''},
      {'type': 'collapse', 'path': 'src'},
      {'type': 'open', 'id': 1, 'path': _path},
      {'type': 'image', 'id': 1, 'path': 'src/a.png'},
      {'type': 'find', 'id': 1, 'query': 'a', 'all': false},
    ]) {
      expect(fileAllowed(payload, target), isTrue);
      expect(fileAllowed({...payload, 'channel': 1}, target), isFalse);
      expect(fileAllowed({...payload, 'sessionId': 'other'}, target), isFalse);
    }
    for (final path in ['', '..', '/etc/passwd', 'C:/file', r'..\a', 'a/../b', 'file:///x', 'a\x00b', '//server/foo']) {
      expect(fileAllowed({'type': 'open', 'path': path, 'id': 1}, target), isFalse, reason: path);
    }
    expect(fileAllowed({'type': 'open', 'path': _path, 'id': 1}, null), isFalse);
    expect(fileAllowed({'type': 'image', 'path': _path, 'id': 1}, target), isFalse);
    expect(fileAllowed({'type': 'list', 'path': _path}, target), isFalse);
    expect(fileAllowed({'type': 'find', 'id': 1, 'query': 'x', 'all': 1}, target), isFalse);
    expect(fileAllowed({'type': 'open', 'id': 'x', 'path': 'a.ts'}, target), isFalse);
  });
}
