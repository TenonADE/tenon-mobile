import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/changes_card.dart';
import 'package:tenon_mobile/ui/file_paths.dart';
import 'package:tenon_mobile/ui/session_panel_page.dart';
import 'package:tenon_mobile/ui/step_rows.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'fake_desk.dart';
import 'fake_webview.dart';
import 'items.dart';

const _manifest = PluginManifest(
  id: 'files',
  name: 'Files',
  version: '0.1.0',
  api: 1,
  entry: 'main.js',
  contributes: PluginContributions(
    panels: [
      PluginPanel(
        id: 'files',
        title: 'Files',
        icon: PluginIcon.folder,
        kind: PluginPanelKind.web,
        requires: PluginPanelRequires.project,
        entry: 'ui/index.html',
      ),
    ],
  ),
);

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

  late FakeWebView web;
  Future<FakeDesk> chat(
    WidgetTester tester, {
    String? problem,
    bool split = false,
    ToolKind? tool,
    bool narrow = false,
  }) async {
    tester.usePhone();
    if (split || narrow) {
      tester.view
        ..physicalSize = split ? const Size(900, 600) : const Size(320, 740)
        ..devicePixelRatio = 1;
    }
    if (narrow) {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }
    addTearDown(() => rootBundle.evict('assets/files.html'));
    web = FakeWebView();
    WebViewPlatform.instance = web;
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..pluginPanels = problem != 'old'
      ..relayTier = problem == 'ordinary' ? RelayTier.ordinary : null
      ..sessions = [
        session(
          's',
          title: '主对话',
          projectId: problem == 'missing' ? 'gone' : 'p',
          more: {
            if (problem == 'remote') 'remote': {'peerId': 'other'},
          },
        ),
      ]
      ..runtimes = [runtime('r')]
      ..entities['s'] = [turn('t', ExecutionStatus.completed)]
      ..items['s'] = [
        if (tool != null) edit(tool),
        agent('reply', '[查看源码](src/main.ts#L33)', status: ItemStatus.completed),
      ];
    var streams = 0;
    desk.answer = (request) {
      final result = switch (request.command) {
        ListPlugins() => PluginList(
          plugins: [
            PluginInfo(
              builtin: problem != 'external',
              enabled: problem != 'disabled',
              status: PluginInfoStatus.idle,
              manifest: _manifest,
            ),
          ],
        ),
        OpenPluginPanel() => PluginPanelOpened(
          streamId: 'files-${++streams}',
          context: PluginContext(sessionId: problem == 'mismatch' ? 'other' : 's'),
        ),
        PluginPanelMessage() || ClosePluginPanel() => const Ok(),
        _ => null,
      };
      return result == null ? null : Response(requestId: request.requestId, result: result);
    };
    final computers = await tester.openChat([desk], find.text('查看源码', findRichText: true));
    await tester.waitFor(() => computers.all.single.projects.isNotEmpty);
    await tester.pump();
    return desk;
  }

  Future<void> menu(WidgetTester tester) async {
    await tester.tapOn(find.byTooltip('更多'));
    await tester.tapOn(find.text('文件'));
    expect(find.byType(SessionPanelPage), findsOneWidget);
  }

  Future<Map<String, Object?>> init(WidgetTester tester) async {
    await tester.show(find.byType(WebViewWidget));
    web.send({'type': 'loaded'});
    web.send({'type': 'ready'});
    await tester.pump();
    return web.posts.lastWhere((p) => p['type'] == 'init');
  }

  testWidgets('顶栏菜单在平板右栏打开当前对话的文件，只转发合法请求', (tester) async {
    final desk = await chat(tester, split: true);
    await menu(tester);
    expect((await init(tester))['target'], isNull);
    expect(tester.getTopLeft(find.byType(SessionPanelPage)).dx, 320);
    final command = desk.commands.whereType<OpenPluginPanel>().single;
    expect([command.pluginId, command.viewId, command.sessionId], ['files', 'files', 's']);
    const list = {'type': 'list', 'path': ''};
    for (final bad in [
      {
        'type': 'open',
        'link': {'type': 'url', 'url': 'https://example.org'},
      },
      {'type': 'send', 'id': 1, 'channel': 7, 'payload': list},
      for (final payload in [
        {'type': 'SendTurn', 'sessionId': 's'},
        {'type': 'OpenPluginPanel', 'pluginId': 'terminal'},
        {'type': 'remember', 'state': {}},
        {'type': 'recall'},
        {...list, 'sessionId': 'other'},
        {'type': 'open', 'id': 9, 'path': '../secret'},
      ])
        {'type': 'send', 'id': 2, 'payload': payload},
    ]) {
      web.send(bad);
    }
    web.send({'type': 'send', 'id': 3, 'payload': list});
    await tester.waitFor(() => web.posts.any((p) => p['type'] == 'sent' && p['id'] == 3));
    final sent = desk.commands.whereType<PluginPanelMessage>().single;
    expect(sent.streamId, 'files-1');
    expect(sent.payload, list);
  });

  testWidgets('没有目录时仍能打开概览，不显示文件入口', (tester) async {
    await chat(tester, problem: 'missing');
    await tester.tapOn(find.byTooltip('更多'));
    expect(find.text('文件'), findsNothing);
    await tester.tapOn(find.text('概览'));
    expect(find.text('信息'), findsOneWidget);
    expect(find.text('任务'), findsNothing);
  });

  testWidgets('过程行和汇总的箭头不切换展开，保留工具行号', (tester) async {
    await chat(tester, tool: ToolKind.edit);
    final buttons = find.byTooltip('在文件面板打开');
    expect(buttons, findsNWidgets(2));
    // 过程行里的箭头不超过收起的行高，汇总里的照常 44。
    expect(tester.getSize(buttons.first).height, tester.element(buttons.first).sizes.stepRow);
    expect(tester.getSize(buttons.last).height, 44);
    await tester.tapOn(find.descendant(of: find.byType(ChangesCard), matching: find.byType(FoldRow)));
    expect(find.byType(DiffView), findsOneWidget);
    for (final button in [buttons.first, buttons.last]) {
      await tester.tapOn(button);
      expect((await init(tester))['target'], target.toJson());
      web.send({'type': 'close'});
      await tester.pumpAndSettle();
      expect(find.byType(DiffView), findsOneWidget);
    }
  });

  testWidgets('删除的文件没有箭头', (tester) async {
    await chat(tester, tool: ToolKind.delete);
    expect(find.byTooltip('在文件面板打开'), findsNothing);
  });

  testWidgets('回复链接带行号，系统和顶栏返回先交给文件页，再关页', (tester) async {
    await chat(tester, narrow: true);
    await tester.tapOn(find.text('查看源码', findRichText: true));
    expect((await init(tester))['target'], {'type': 'file', 'path': 'src/main.ts', 'line': 33});
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(web.posts.last['type'], 'back');
    expect(find.byType(SessionPanelPage), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回').last);
    expect(web.posts.where((p) => p['type'] == 'back'), hasLength(2));
    web.send({'type': 'close'});
    await tester.pumpAndSettle();
    expect(find.byType(SessionPanelPage), findsNothing);
  });

  testWidgets('回前台不重复开，断线换通道，保留合法状态并忽略旧消息', (tester) async {
    final desk = await chat(tester);
    await menu(tester);
    await init(tester);
    final state = {
      'view': 'file',
      'expanded': ['src'],
      'all': false,
      'raw': false,
      'treeTop': 230,
      'file': 'src/a.ts',
      'line': 6,
      'top': 450,
    };
    for (final value in [
      state,
      {...state, 'file': '../x'},
      {
        ...state,
        'expanded': ['/etc'],
      },
      {...state, 'pluginId': 'git'},
    ]) {
      web.send({
        'type': 'update',
        'change': {'state': value},
      });
    }
    for (final phase in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(phase);
    }
    await tester.pump();
    expect(desk.commands.whereType<OpenPluginPanel>(), hasLength(1));
    final restore = desk.cut();
    await tester.show(find.textContaining('电脑已离线'));
    restore();
    expect((await init(tester))['state'], state);
    await tester.waitFor(() => desk.credited.contains('files-2'));
    for (final stream in ['files-1', 'files-2']) {
      desk.send(PluginPanelData(streamId: stream, payload: {'stream': stream}));
    }
    await tester.waitFor(() => web.posts.any((p) => p['type'] == 'message'));
    expect(web.posts.where((p) => p['type'] == 'message').single['payload'], {'stream': 'files-2'});
  });

  for (final (problem, reason) in [
    ('old', '版本太旧'),
    ('ordinary', '基础中继'),
    ('disabled', '关掉了'),
    ('external', '版本太旧'),
    ('mismatch', '打不开面板'),
  ]) {
    testWidgets('打不开时解释原因 $problem', (tester) async {
      final desk = await chat(tester, problem: problem);
      await menu(tester);
      await tester.show(find.textContaining(reason));
      if (problem != 'mismatch') expect(desk.commands.whereType<OpenPluginPanel>(), isEmpty);
    });
  }

  testWidgets('网页超时后重试换通道', (tester) async {
    final desk = await chat(tester);
    await menu(tester);
    await tester.show(find.byType(WebViewWidget));
    await tester.pump(const Duration(seconds: 16));
    await tester.tapOn(find.text('重试'));
    await init(tester);
    expect(desk.commands.whereType<OpenPluginPanel>(), hasLength(2));
  });
}
