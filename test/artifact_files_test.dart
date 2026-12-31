import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/artifact_theme.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/l10n/strings_en.dart';
import 'package:tenon_mobile/l10n/strings_zh.dart';
import 'package:tenon_mobile/state/artifact_files.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/ui/files_page.dart';
import 'package:tenon_mobile/ui/html_run_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

ArtifactFileData part(List<int> bytes, {int offset = 0, int? size, String version = 'v1'}) => ArtifactFileData(
  version: version,
  mimeType: 'text/html; charset=utf-8',
  size: size ?? bytes.length,
  offset: offset,
  data: base64Encode(bytes),
);

class _Client extends Fake implements DaemonClient {
  @override
  bool ordinary = false;
  bool supported = true;
  bool snapshots = true;
  @override
  bool get unifiedWorkbench => supports((f) => f.unifiedWorkbench);
  ConnectionStatus status = ConnectionStatus.open;
  final requests = <ReadArtifactFile>[];
  FutureOr<ArtifactFileData> Function(ReadArtifactFile) reply = (_) => part([1]);

  @override
  bool supports(bool? Function(PeerFeatures) feature) =>
      feature(DaemonClient.features) == true &&
      feature(PeerFeatures(artifactFiles: supported, unifiedWorkbench: snapshots)) == true;

  @override
  Future<T> request<T extends CommandResult>(Command command, {String? requestId}) async {
    requests.add(command as ReadArtifactFile);
    return await reply(command) as T;
  }

  Future<ArtifactFile> read([String path = 'index.html', String session = 's', String? project]) =>
      readArtifactFile(this, status: () => status, sessionId: session, path: path, projectId: project);
}

class _Computer extends Fake implements Computer {
  @override
  List<Session>? get sessions => null;

  @override
  List<Project> get projects => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('发布的 HTML 保留文档类型和页面样式，主题只写入返回副本', () async {
    const original = '<!DOCTYPE html><html lang="zh"><head><style>body{color:red}</style></head><body>中文</body>';
    final file = (bytes: utf8.encode(original), mimeType: 'text/html; charset=utf-8');
    for (final mode in Brightness.values) {
      final variables = artifactVariables(mode == Brightness.dark ? TenonColors.dark : TenonColors.light, mode);
      final themed = await themedArtifact(file, variables);
      final html = utf8.decode(themed.bytes);
      expect(html, startsWith('<!DOCTYPE html><html lang="zh"><head><style>@layer tenon'));
      expect(html, contains('color-scheme: ${mode.name}'));
      expect(html, contains('--tenon-chart-5'));
      expect(html, contains('.tenon-card'));
      expect(html, endsWith('</style><style>body{color:red}</style></head><body>中文</body>'));
      expect(html, isNot(contains('<script')));
      expect(utf8.decode(file.bytes), original);
      final asset = (bytes: file.bytes, mimeType: 'text/plain');
      expect((await themedArtifact(asset, variables)).bytes, same(file.bytes));
    }
    expect((await themedArtifact(file, null)).bytes, same(file.bytes));
  });

  late _Client client;
  setUp(() => client = _Client());

  Future<ArtifactFile> snapshot(String id, int version, [String path = 'index.html']) =>
      readArtifactFile(client, status: () => client.status, artifactId: id, artifactVersion: version, path: path);

  test('快照按电脑、产物、版本和路径隔离，分片指纹独立，清理实时目录不影响重进', () async {
    client.reply = (r) => r.offset == null ? part([1, 2], size: 3) : part([3], offset: 2, size: 3);
    final file = await snapshot('a', 2);
    expect(file.bytes, [1, 2, 3]);
    const first = {
      'type': 'ReadArtifactFile',
      'source': 'artifact',
      'artifactId': 'a',
      'artifactVersion': 2,
      'path': 'index.html',
    };
    expect(client.requests.map((r) => r.toJson()), [
      first,
      {...first, 'version': 'v1', 'offset': 2},
    ]);
    clearArtifactFiles(client, 'a');
    expect((await snapshot('a', 2)).bytes, same(file.bytes));
    await snapshot('a', 1);
    await snapshot('b', 2);
    await snapshot('a', 2, 'style.css');
    expect(client.requests, hasLength(8));
    clearArtifactSnapshots(client, 'a');
    await snapshot('b', 2);
    await snapshot('a', 2);
    expect(client.requests, hasLength(10));
  });

  test('快照读取和命中缓存均需两项能力，不接受基础中继和无效版本', () async {
    await snapshot('a', 1);
    client.ordinary = true;
    await expectLater(snapshot('a', 1), throwsA(ArtifactProblem.ordinary));
    client.ordinary = false;
    client.snapshots = false;
    await expectLater(snapshot('a', 1), throwsA(ArtifactProblem.outdated));
    client.snapshots = true;
    client.supported = false;
    await expectLater(snapshot('a', 1), throwsA(ArtifactProblem.outdated));
    client.supported = true;
    await expectLater(snapshot('a', 0), throwsA(ArtifactProblem.failed));
    expect(client.requests, hasLength(1));
  });

  test('按相对路径和项目读取，第二片开始带版本和偏移，缓存完整文件', () async {
    client.reply = (command) => command.offset == null ? part([1, 2], size: 3) : part([3], offset: 2, size: 3);
    final file = await client.read('./src/a.html', 'session', 'p');
    expect(file.bytes, [1, 2, 3]);
    expect(file.mimeType, 'text/html; charset=utf-8');
    expect((await client.read('src/a.html', 'session', 'p')).bytes, same(file.bytes));
    const first = {
      'type': 'ReadArtifactFile',
      'source': 'file',
      'path': 'src/a.html',
      'sessionId': 'session',
      'projectId': 'p',
    };
    expect(client.requests.map((r) => r.toJson()), [
      first,
      {...first, 'version': 'v1', 'offset': 2},
    ]);
  });

  test('空文件成功，并发请求只读一次', () async {
    client.reply = (_) => part([]);
    final files = await Future.wait([client.read(), client.read()]);
    expect(files.every((f) => f.bytes.isEmpty), isTrue);
    expect(client.requests, hasLength(1));
  });

  const changed = RequestFailed(CommandError(code: 'FileChanged', message: 'changed'));
  test('FileChanged 丢掉旧分片，从第一片重新读，最多一次', () async {
    client.reply = (_) => switch (client.requests.length) {
      1 => part([1], size: 2),
      2 => throw changed,
      _ => part([3, 4], version: 'v2'),
    };
    expect((await client.read()).bytes, [3, 4]);
    expect(client.requests.map((c) => (c.offset, c.version)), [(null, null), (1, 'v1'), (null, null)]);
    client.reply = (_) => throw changed;
    await expectLater(client.read('changed'), throwsA(ArtifactProblem.failed));
    expect(client.requests, hasLength(5));
  });

  test('拒绝错位、空分片、跨版本拼接、越界和超过 512 KiB 的片', () async {
    for (final bad in [
      part([], size: 1),
      part([1], offset: 1),
      part([1, 2], size: 1),
      part([1], version: ''),
      part(Uint8List(512 * 1024 + 1)),
    ]) {
      client.reply = (_) => bad;
      await expectLater(client.read(), throwsA(ArtifactProblem.failed));
    }
    client.reply = (c) => c.offset == null ? part([1], size: 2) : part([2], offset: 1, size: 2, version: 'v2');
    await expectLater(client.read(), throwsA(ArtifactProblem.failed));
    client.reply = (_) => part([], size: 20 * 1024 * 1024 + 1);
    await expectLater(client.read(), throwsA(ArtifactProblem.tooLarge));
  });

  test('LRU 最多 64 项，按电脑、会话和项目隔离，可按条或会话清除', () async {
    for (var i = 0; i < 64; i++) {
      await client.read('$i');
    }
    await client.read('0');
    await client.read('64');
    await client.read('0');
    expect(client.requests, hasLength(65));
    await client.read('1');
    expect(client.requests, hasLength(66));
    await client.read('0', 's', 'p');
    await client.read('0', 'other');
    clearArtifactFiles(client, 's', path: '0');
    await client.read('0');
    await client.read('0', 's', 'p');
    expect(client.requests, hasLength(69));
    clearArtifactFiles(client, 's');
    await client.read('0', 's', 'p');
    await client.read('0', 'other');
    expect(client.requests, hasLength(70));
    final other = _Client();
    await other.read('0', 'other');
    expect(other.requests, hasLength(1));
  });

  test('LRU 达到 32 MiB 后按字节淘汰，允许 20 MiB 的单文件', () async {
    final chunk = base64Encode(Uint8List(512 * 1024));
    client.reply = (c) => ArtifactFileData(
      version: 'v',
      mimeType: 'image/png',
      offset: c.offset ?? 0,
      size: (c.path == 'a' ? 20 : 12) * 1024 * 1024,
      data: chunk,
    );
    await client.read('a');
    await client.read('b');
    await client.read('a');
    expect(client.requests, hasLength(64));
    client.reply = (_) => part([1]);
    await client.read('c');
    await client.read('a');
    expect((await client.read('b')).bytes, [1]);
    expect(client.requests, hasLength(66));
  });

  test('刷新后迟到的请求不得覆盖新缓存', () async {
    final pending = Completer<ArtifactFileData>();
    client.reply = (_) => pending.future;
    final old = expectLater(client.read(), throwsA(ArtifactProblem.failed));
    await Future<void>.delayed(Duration.zero);
    clearArtifactFiles(client, 's');
    client.reply = (_) => part([2]);
    expect((await client.read()).bytes, [2]);
    pending.complete(part([1]));
    await old;
    expect((await client.read()).bytes, [2]);
    expect(client.requests, hasLength(2));
  });

  test('断线、基础中继、旧版电脑分开提示，缓存命中也要核对', () async {
    await client.read();
    client.status = ConnectionStatus.reconnecting;
    await expectLater(client.read(), throwsA(ArtifactProblem.offline));
    client.status = ConnectionStatus.open;
    client.ordinary = true;
    client.supported = false;
    await expectLater(client.read(), throwsA(ArtifactProblem.ordinary));
    client.ordinary = false;
    await expectLater(client.read(), throwsA(ArtifactProblem.outdated));
    expect(client.requests, hasLength(1));
    expect(artifactMessage(StringsZh(), ArtifactProblem.ordinary), contains('基础中继'));
    expect(artifactMessage(StringsEn(), ArtifactProblem.ordinary), contains('basic relay'));
    expect(artifactMessage(StringsZh(), ArtifactProblem.outdated), contains('更新'));
    expect(artifactMessage(StringsEn(), ArtifactProblem.outdated), contains('Update'));
  });

  test('只接受当前 openId 和根目录内的相对路径', () {
    expect(artifactRequestPath('id', 'id', './目录/有 空格.css'), '目录/有 空格.css');
    expect(artifactRequestPath('id', 'old', 'x'), isNull);
    expect(artifactRequestPath('', '', 'x'), isNull);
    for (final bad in [
      null,
      1,
      '',
      '../a',
      '/abs',
      'a/../b',
      'a//b',
      'a/./b',
      'a/',
      r'a\b',
      'https://x',
      'C:/x',
      'x\x00',
      '%2e%2e/x',
      'a%2fb',
      'a%5Cb',
      'x' * 4097,
    ]) {
      expect(artifactRequestPath('id', 'id', bad), isNull, reason: '$bad');
    }
  });

  test('Domo 私有工作目录内的绝对路径可直接运行 HTML', () {
    const work = '/Users/demo/.tenon/agents/domo';
    const domo = Session(
      id: 'domo',
      projectId: 'scratch:domo',
      runtimeId: 'codex',
      kind: SessionKind.main,
      readOnly: false,
      canDelegate: true,
      config: SessionConfig(),
      plugins: [SessionPlugin(pluginId: 'super-agent')],
      workspace: SessionWorkspace(path: work),
    );
    final root = fileRoots(_Computer(), domo).first;
    final file = linkedReplyFile('$work/work/message-colors.html', root)!;
    expect(file.path, 'work/message-colors.html');
    final run = htmlRunTarget(file, artifactProblem(client.status, client))!;
    expect(run.path, file.path);
    expect(run.projectId, isNull);
    expect(linkedReplyFile('/Users/demo/.tenon/agents/other/work/message-colors.html', root), isNull);
  });

  test('正文 HTML 和 HTM 直达运行页，行号、其他文件和不可用连接保留文件面板', () {
    PluginArtifactFileLink? target(String url, [ArtifactProblem? problem]) =>
        htmlRunTarget(linkedReplyFile(url, '/project')!, problem);
    expect(linkedReplyFile('bad%xx.html', '/project'), isNull);
    expect(target('/project/index.html')?.path, 'index.html');
    expect(target('./目录/a%20b.HTM')?.path, '目录/a b.HTM');
    for (final url in ['index.html:9', 'index.HTML#L2-L5', './file.js']) {
      expect(target(url), isNull);
    }
    for (final problem in [ArtifactProblem.ordinary, ArtifactProblem.offline, ArtifactProblem.outdated]) {
      expect(target('index.html', problem), isNull);
    }
  });
}
