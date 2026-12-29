import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/session_panel_page.dart';
import 'package:tenon_mobile/ui/terminal_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'fake_desk.dart';
import 'fake_webview.dart';
import 'items.dart';

class _Browser extends UrlLauncherPlatform {
  final opened = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    expect(options.mode, PreferredLaunchMode.externalApplication);
    opened.add(url);
    return true;
  }
}

const _manifest = PluginManifest(
  id: 'terminal',
  name: 'Terminal',
  version: '0.1.0',
  api: 1,
  entry: 'main.js',
  contributes: PluginContributions(
    panels: [
      PluginPanel(
        id: 'terminal',
        title: 'Terminal',
        icon: PluginIcon.terminal,
        kind: PluginPanelKind.web,
        multiple: true,
        requires: PluginPanelRequires.project,
        entry: 'ui/index.html',
      ),
    ],
  ),
);
const _first = '76543210-0000-4000-a000-123456789abc';
const _second = '76543210-0000-4000-a000-123456789def';
const _start = {'type': 'start', 'cols': 40, 'rows': 20};
const _input = {'type': 'input', 'data': 'hello\r'};

void main() {
  test('终端脚本与 CSP 哈希匹配，不能加载网络资源', () {
    final html = File('assets/terminal.html').readAsStringSync();
    final script = RegExp('<script>(.*?)</script>', dotAll: true).allMatches(html).single[1]!;
    expect(html, contains("script-src 'sha256-${base64.encode(sha256.convert(utf8.encode(script)).bytes)}';"));
    for (final name in ['default-src', 'connect-src', 'base-uri', 'form-action']) {
      expect(html, contains("$name 'none'"));
    }
  });

  test('只接受终端操作和有界字段', () {
    for (final payload in <Map<String, Object?>>[
      _start,
      {..._start, 'type': 'restart'},
      {..._start, 'type': 'resize'},
      _input,
      {'type': 'clear'},
    ]) {
      expect(terminalAllowed(payload), isTrue);
      for (final key in ['sessionId', 'pluginId', 'streamId', 'cwd', 'terminalId']) {
        expect(terminalAllowed({...payload, key: 'other'}), isFalse);
      }
    }
    for (final payload in <Map<String, Object?>>[
      {'type': 'start'},
      {'type': 'SendTurn'},
      {'type': 'open'},
      {'type': 'update'},
      {'type': 'input', 'data': 42},
      {'type': 'input', 'data': ''},
      {'type': 'input', 'data': 'x' * 100001},
      for (final value in [0, 1, -1, 501, 1.5, '2', null]) {..._start, 'cols': value},
      for (final value in [0, -1, 301, 2.5, '2', null]) {..._start, 'rows': value},
    ]) {
      expect(terminalAllowed(payload), isFalse);
    }
  });

  late FakeWebView web;
  late FakeDesk desk;
  var streams = 0;
  Future<void> menu(WidgetTester tester) async {
    await tester.tapOn(find.byTooltip('更多'));
    await tester.tapOn(find.text('终端'));
    expect(find.byType(SessionPanelPage), findsOneWidget);
  }

  Future<void> open(WidgetTester tester, {String? problem, bool split = false}) async {
    tester.usePhone();
    tester.view
      ..physicalSize = split ? const Size(900, 600) : const Size(320, 740)
      ..devicePixelRatio = 1;
    addTearDown(() => rootBundle.evict('assets/terminal.html'));
    WebViewPlatform.instance = web = FakeWebView();
    desk = (await tester.runAsync(() {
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
          projectId: 'p',
          more: {
            if (problem == 'remote') 'remote': {'peerId': 'other'},
          },
        ),
      ]
      ..runtimes = [runtime('r')]
      ..entities['s'] = [turn('t', ExecutionStatus.completed)]
      ..items['s'] = [agent('reply', '已完成', status: ItemStatus.completed)];
    streams = 0;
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
          streamId: 'term-${++streams}',
          context: PluginContext(
            sessionId: problem == 'mismatch' ? 'other' : 's',
            cwd: problem == 'cwd' ? null : '/project/tree',
          ),
        ),
        PluginPanelMessage() || Unsubscribe() || ClosePluginPanel() => const Ok(),
        _ => null,
      };
      return result == null ? null : Response(requestId: request.requestId, result: result);
    };
    final computers = await tester.openChat([desk], find.text('已完成', findRichText: true));
    await tester.waitFor(() => computers.all.single.projects.isNotEmpty);
    await tester.pump();
    await menu(tester);
  }

  void send(Object payload) => web.send({'type': 'send', 'id': 1, 'payload': payload});
  Future<void> init(WidgetTester tester, {String id = _first, bool busy = false}) async {
    await tester.show(find.byType(WebViewWidget));
    web.send({'type': 'loaded'});
    web.send({'type': 'ready'});
    final init = web.posts.lastWhere((p) => p['type'] == 'init');
    expect(init['cwd'], '/project/tree');
    expect(init.containsKey('state'), isFalse);
    send(_input);
    send(_start);
    await tester.waitFor(
      () =>
          desk.credited.contains('term-$streams') &&
          desk.commands.whereType<PluginPanelMessage>().any((m) => m.streamId == 'term-$streams'),
    );
    desk.send(
      PluginPanelData(
        streamId: 'term-$streams',
        payload: {'type': 'state', 'terminalId': id, 'title': 'shell', 'busy': busy},
      ),
    );
    await tester.show(find.byTooltip('切换终端'));
    web.send({'type': 'received'});
  }

  testWidgets('平板右栏按当前对话打开，拒绝串台、伪造状态、越界和剪贴板消息', (tester) async {
    final browser = _Browser();
    final original = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = browser;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    await open(tester, split: true);
    await init(tester);
    expect(tester.getTopLeft(find.byType(SessionPanelPage)).dx, 320);
    final command = desk.commands.whereType<OpenPluginPanel>().single;
    expect([command.pluginId, command.viewId, command.sessionId, command.state], ['terminal', 'terminal', 's', null]);
    final copies = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copies.add(call.arguments);
      return null;
    });
    for (final bad in [
      {'type': 'copy', 'text': 'overwrite', 'id': 1},
      {
        'type': 'open',
        'link': {'type': 'url', 'url': 'https://bad.example'},
      },
      {'type': 'url', 'url': 'https://bad.example', 'streamId': 'other'},
      for (final url in [
        'tenon://session/s',
        'file:///a',
        'javascript:alert(1)',
        'http:foo',
        'https://a@b',
        'http://x\ny',
        'https://x/\u0000',
        'http://x/\u005c',
        "https://x/${'a' * 8192}",
      ])
        {'type': 'url', 'url': url},
      {'type': 'send', 'id': 1, 'sessionId': 'other', 'payload': _input},
      for (final id in [-1, 0, 2147483648, '1']) {'type': 'send', 'id': id, 'payload': _input},
    ]) {
      web.send(bad);
    }
    send(_start);
    send({..._start, 'type': 'restart'});
    send({'type': 'input', 'data': 'oops', 'streamId': 'other'});
    send({'type': 'OpenPluginPanel', 'pluginId': 'files'});
    send({'type': 'SendTurn', 'sessionId': 'other'});
    web.send({'type': 'url', 'url': 'https://example.org/path'});
    web.send({'type': 'url', 'url': 'http://example.org/'});
    send(_input);
    await tester.waitFor(() => desk.commands.whereType<PluginPanelMessage>().length >= 2);
    expect(desk.commands.whereType<PluginPanelMessage>().map((m) => m.payload), [_start, _input]);
    expect(copies, isEmpty);
    expect(browser.opened, ['https://example.org/path', 'http://example.org/']);
  });

  testWidgets('返回只断开显示，再打开用电脑发来的标识，网页不能换终端', (tester) async {
    await open(tester);
    await init(tester);
    web.send({
      'type': 'update',
      'change': {
        'state': {'terminalId': _second},
      },
    });
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(web.posts.last['type'], 'back');
    web.send({'type': 'close'});
    await tester.pumpAndSettle();
    await tester.waitFor(() => desk.commands.whereType<Unsubscribe>().any((m) => m.streamId == 'term-1'));
    expect(desk.commands.whereType<ClosePluginPanel>(), isEmpty);
    await menu(tester);
    await init(tester);
    expect(desk.commands.whereType<OpenPluginPanel>().last.state, {'terminalId': _first});
  });

  testWidgets('切换、新建和关闭，忙碌时可取消，关闭最后一个回对话', (tester) async {
    await open(tester);
    await init(tester);
    await tester.tapOn(find.byTooltip('切换终端'));
    await tester.tapOn(find.text('新建终端'));
    await init(tester, id: _second);
    expect(desk.commands.whereType<OpenPluginPanel>().last.state, isNull);
    await tester.tapOn(find.byTooltip('切换终端'));
    await tester.tapOn(find.text('终端 1 · shell'));
    await init(tester, busy: true);
    expect(desk.commands.whereType<OpenPluginPanel>().last.state, {'terminalId': _first});
    for (final action in ['取消', '关闭当前终端']) {
      await tester.tapOn(find.byTooltip('切换终端'));
      await tester.tapOn(find.text('关闭当前终端'));
      expect(find.textContaining('还有程序在运行'), findsOneWidget);
      expect(desk.commands.whereType<ClosePluginPanel>(), isEmpty);
      await tester.tapOn(find.text(action).last);
    }
    await init(tester, id: _second);
    expect(desk.commands.whereType<OpenPluginPanel>().last.state, {'terminalId': _second});
    await tester.tapOn(find.byTooltip('切换终端'));
    await tester.tapOn(find.text('关闭当前终端'));
    await tester.waitFor(() => desk.commands.whereType<ClosePluginPanel>().length == 2);
    expect(desk.commands.whereType<ClosePluginPanel>().map((m) => m.streamId), ['term-3', 'term-4']);
    expect(find.byType(SessionPanelPage), findsNothing);
  });

  testWidgets('回前台不重开，断线换通道，只收新输出，不补发旧输入', (tester) async {
    await open(tester);
    await init(tester);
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
    expect(streams, 1);
    final restore = desk.cut();
    await tester.show(find.textContaining('电脑已离线'));
    send({'type': 'input', 'data': 'lost'});
    restore();
    await init(tester);
    expect(desk.commands.whereType<OpenPluginPanel>().last.state, {'terminalId': _first});
    for (final stream in ['term-1', 'term-2']) {
      desk.send(PluginPanelData(streamId: stream, payload: {'type': 'data', 'data': stream}));
    }
    send(_input);
    await tester.waitFor(() => desk.commands.whereType<PluginPanelMessage>().length >= 3);
    expect(desk.commands.whereType<PluginPanelMessage>().map((m) => m.payload), [_start, _start, _input]);
    expect(
      web.posts
          .where((m) => m['type'] == 'message')
          .map((m) => m['payload'])
          .whereType<Map>()
          .where((p) => p['type'] == 'data')
          .single['data'],
      'term-2',
    );
  });

  testWidgets('Agent 远程执行时仍用对话所在电脑和工作目录', (tester) async {
    await open(tester, problem: 'remote');
    await init(tester);
    expect(desk.commands.whereType<OpenPluginPanel>().single.sessionId, 's');
  });

  testWidgets('电脑上的工作目录丢失时展示插件原因和重试办法', (tester) async {
    await open(tester);
    await init(tester);
    desk.send(const StreamEnd(streamId: 'term-1', reason: '文件夹不存在：/project/tree'));
    await tester.show(find.textContaining('文件夹不存在：/project/tree'));
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('加载超时可重试，旧页面不再接收输入', (tester) async {
    await open(tester);
    await tester.show(find.byType(WebViewWidget));
    await tester.pump(const Duration(seconds: 16));
    await tester.tapOn(find.text('重试'));
    await init(tester);
    expect(desk.commands.whereType<PluginPanelMessage>().single.streamId, 'term-2');
  });

  for (final (problem, reason) in [
    ('old', '版本太旧'),
    ('ordinary', '基础中继'),
    ('disabled', '关掉了'),
    ('external', '版本太旧'),
    ('mismatch', '打不开面板'),
    ('cwd', '打不开面板'),
  ]) {
    testWidgets('打不开时解释原因 $problem', (tester) async {
      await open(tester, problem: problem);
      await tester.show(find.textContaining(reason));
      expect(desk.commands.whereType<PluginPanelMessage>(), isEmpty);
    });
  }
}
