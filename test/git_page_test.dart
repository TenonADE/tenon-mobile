import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/git_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart' show session;

const _path = '/tenon/src/main.ts';

const _target = PluginDiffLink(path: _path);
const _repo = {'repo': '.'};
final _hash = 'a' * 40;
final _plan = {
  'source': 'main',
  'head': _hash,
  'remote': 'origin',
  'branch': 'main',
  'isDefault': true,
  'setUpstream': false,
};
final _commit = {..._repo, 'message': '保留文字', 'version': 'b' * 64};
final _push = {..._repo, 'plan': _plan, 'confirmed': true};

Map<String, Object?> payload(String method, Object? params) => {'id': 1, 'method': method, 'params': params};

void main() {
  test('工作树链接只认本机当前对话可见的下级委派', () {
    final local = {'sessionId': 'root', 'delegationId': 'd'};
    final sessions = [
      session('root'),
      session('other'),
      session('child', more: {'delegatedFrom': local}),
      session(
        'nested',
        more: {
          'delegatedFrom': {...local, 'sessionId': 'child'},
        },
      ),
      session(
        'away',
        more: {
          'delegatedFrom': {...local, 'deviceId': 'B'},
        },
      ),
      session('archived', more: {'delegatedFrom': local, 'archived': true}),
    ];
    expect(gitRelatedSession('root', 'nested', sessions)?.id, 'nested');
    for (final id in ['other', 'away', 'archived', 'missing', 'root']) {
      expect(gitRelatedSession('root', id, sessions), isNull);
    }
  });

  test('Git 页只执行匹配哈希的脚本，禁止联网和表单提交', () {
    final html = File('assets/git.html').readAsStringSync();
    final script = RegExp('<script type="module">(.*?)</script>', dotAll: true).allMatches(html).single[1]!;
    expect(html, contains("script-src 'sha256-${base64.encode(sha256.convert(utf8.encode(script)).bytes)}';"));
    for (final name in ['default-src', 'connect-src', 'base-uri', 'form-action']) {
      expect(html, contains("$name 'none'"));
    }
  });

  test('Git 请求逐项校验，操作名、通道、会话和额外字段不能混入', () {
    for (final (method, params) in <(String, Map<String, Object?>)>[
      ('start', {}),
      ('start', _repo),
      ('select', {'repo': 'plugins/git'}),
      ('refresh', {}),
      ('scan', {}),
      ('visible', {'visible': false}),
      ('locate', {'path': _path}),
      ('diff', {..._repo, 'group': 'staged', 'path': 'a.ts'}),
      ('diff', {..._repo, 'commit': _hash, 'path': 'b', 'from': 'a'}),
      (
        'stage',
        {
          ..._repo,
          'paths': ['src/a.ts'],
        },
      ),
      (
        'unstage',
        {
          ..._repo,
          'paths': ['src/a.ts'],
        },
      ),
      ('discard', {..._repo, 'group': 'untracked', 'path': 'a', 'stamp': ':1:2:3'}),
      ('commit', _commit),
      ('push', _push),
      ('pull', {..._repo, 'branch': 'main'}),
      ('fetch', _repo),
      ('switch', {..._repo, 'remote': 'origin', 'branch': 'topic/a'}),
      ('create', {..._repo, 'branch': 'fix/a'}),
      ('cancel', {..._repo, 'op': 1}),
      ('dismiss', {..._repo, 'op': 1}),
      ('log', {..._repo, 'skip': 0}),
      ('worktrees', _repo),
      ('worktreeChanges', {..._repo, 'tree': 'c' * 64}),
      ('worktreeDiff', {..._repo, 'tree': 'c' * 64, 'group': 'unstaged', 'path': 'src/main.ts'}),
      ('graph', {..._repo, 'filters': <String, Object?>{}}),
      (
        'graph',
        {
          ..._repo,
          'filters': {
            'query': 'feature',
            'branch': 'refs/heads/main',
            'author': 'Alice',
            'since': 10,
            'until': 100,
            'path': 'lib/a.dart',
          },
          'cursor': '8a66aab2-ea0d-4444-ab17-f8b01471c379',
        },
      ),
      ('commitDetail', {..._repo, 'hash': _hash}),
      ('branches', _repo),
    ]) {
      expect(gitAllowed(payload(method, params), _target), isTrue, reason: method);
      expect(gitAllowed({...payload(method, params), 'sessionId': 's'}, _target), isFalse);
      expect(gitAllowed(payload(method, {...params, 'streamId': 'other'}), _target), isFalse);
    }
    for (final bad in [
      payload('OpenPluginPanel', _repo),
      payload('push', {..._push, 'confirmed': false}),
      payload('push', {
        ..._push,
        'plan': {..._plan, 'force': true},
      }),
      payload('push', {
        ..._push,
        'plan': {..._plan, 'head': 'HEAD'},
      }),
      payload('create', {..._repo, 'branch': '--force'}),
      payload('switch', {..._repo, 'branch': 'a', 'remote': false}),
      payload('commit', {..._commit, 'message': false}),
      payload('commit', {..._commit, 'version': 'HEAD'}),
      payload('log', {..._repo, 'skip': -1}),
      payload('worktrees', {..._repo, 'path': '/other'}),
      payload('worktreeChanges', {..._repo, 'tree': '../other'}),
      payload('worktreeDiff', {..._repo, 'tree': 'c' * 64, 'group': 'staged', 'path': '../secret'}),
      payload('worktreeDiff', {..._repo, 'tree': 'c' * 64, 'group': 'staged', 'path': 'a', 'from': 'b'}),
      payload('worktreeRemove', {..._repo, 'tree': 'c' * 64}),
      payload('graph', {
        ..._repo,
        'filters': {'path': '../private'},
      }),
      payload('graph', {
        ..._repo,
        'filters': {'branch': '--all'},
      }),
      payload('graph', {
        ..._repo,
        'filters': {'author': 'A\nB'},
      }),
      payload('graph', {
        ..._repo,
        'filters': {'since': -1},
      }),
      payload('graph', {
        ..._repo,
        'filters': {'command': 'fetch'},
      }),
      payload('graph', {..._repo, 'filters': <String, Object?>{}, 'cursor': 'invalid'}),
      payload('cancel', {..._repo, 'op': 0}),
      payload('discard', {..._repo, 'group': 'staged', 'path': 'a', 'stamp': 'stamp'}),
      payload('diff', {..._repo, 'commit': _hash, 'path': 'a', 'from': '../b'}),
      payload('locate', {'path': 'other'}),
      payload('fetch', {'repo': '..'}),
      for (final path in ['/etc/passwd', '../x', 'x/../y', r'..\x', 'C:/x', 'a\x00b', '', null])
        payload('stage', {
          ..._repo,
          'paths': ['a', path],
        }),
    ]) {
      expect(gitAllowed(bad, _target), isFalse, reason: '$bad');
    }
    expect(gitAllowed(payload('locate', {'path': _path}), null), isFalse);
  });
}
