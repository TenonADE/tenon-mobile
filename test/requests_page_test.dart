import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/app_shell.dart';
import 'package:tenon_mobile/ui/requests_page.dart';
import 'package:tenon_mobile/ui/session_panel_page.dart';
import 'package:tenon_mobile/ui/usage_sheet.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'fake_desk.dart';
import 'fake_webview.dart';
import 'items.dart';

PluginInfo plugin({bool enabled = true, bool builtin = true, bool failed = false}) => PluginInfo(
  builtin: builtin,
  enabled: enabled,
  status: failed
      ? PluginInfoStatus.failed
      : enabled
      ? PluginInfoStatus.idle
      : PluginInfoStatus.disabled,
  manifest: const PluginManifest(
    id: 'requests',
    name: 'Requests',
    version: '0.1.0',
    api: 1,
    entry: 'main.js',
    activation: PluginManifestActivation.onDemand,
    contributes: PluginContributions(
      panels: [
        PluginPanel(
          id: 'requests',
          title: 'Requests',
          icon: PluginIcon.activity,
          kind: PluginPanelKind.web,
          requires: PluginPanelRequires.session,
          entry: 'ui/index.html',
        ),
      ],
    ),
  ),
);

void main() {
  test('内置请求页只执行哈希匹配的脚本，禁止联网、表单和外部资源', () {
    final html = File('assets/requests.html').readAsStringSync();
    final script = RegExp('<script>(.*?)</script>', dotAll: true).allMatches(html).single[1]!;
    expect(html, contains("script-src 'sha256-${base64.encode(sha256.convert(utf8.encode(script)).bytes)}';"));
    for (final name in ['default-src', 'connect-src', 'base-uri', 'form-action']) {
      expect(html, contains("$name 'none'"));
    }
  });

  const target = PluginRequestLink(sessionId: 's', runId: 'r', at: 100);
  final locate = {'type': 'locate', 'id': 1, 'target': target.toJson()};
  test('只接受请求插件的读操作和指定的定位目标', () {
    for (final payload in <Map<String, Object?>>[
      locate,
      {'type': 'list', 'limit': 100},
      {'type': 'detail', 'id': 2, 'key': 'a'},
      {'type': 'search', 'id': 3, 'key': 'a', 'query': 'x'},
      {'type': 'items', 'id': 4, 'key': 'a', 'section': 'output', 'from': 0},
      {'type': 'text', 'id': 5, 'key': 'a', 'section': 'raw', 'from': 0, 'index': 0},
      {'type': 'lines', 'id': 6, 'source': 0, 'file': 0, 'from': 0},
      {'type': 'line', 'id': 7, 'source': 0, 'file': 0, 'from': 0, 'line': 0},
    ]) {
      expect(requestAllowed(payload, target), isTrue, reason: '$payload');
      expect(requestAllowed({...payload, 'sessionId': 'other'}, target), isFalse);
    }
    expect(requestAllowed(locate, null), isFalse);
    for (final field in ['runId', 'at', 'sessionId', 'type']) {
      expect(
        requestAllowed({
          ...locate,
          'target': {...target.toJson(), field: 'other'},
        }, target),
        isFalse,
      );
    }
  });

  late FakeWebView web;
  Future<FakeDesk> open(WidgetTester tester, {String? problem, bool split = false, bool empty = false}) async {
    tester.usePhone();
    if (split) {
      tester.view
        ..physicalSize = const Size(900, 600)
        ..devicePixelRatio = 1;
    }
    addTearDown(() => rootBundle.evict('assets/requests.html'));
    web = FakeWebView();
    WebViewPlatform.instance = web;
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..pluginPanels = problem != 'old'
      ..relayTier = problem == 'ordinary' ? RelayTier.ordinary : null
      ..requests = empty ? [] : [usageRecord(at: 200, input: 42), usageRecord(at: 100, input: 21)]
      ..sessions = [
        session(
          's',
          title: '主对话',
          more: {
            if (problem == 'remote') 'remote': {'peerId': 'elsewhere'},
          },
        ),
      ]
      ..runtimes = [runtime('r')]
      ..entities['s'] = [turn('t', ExecutionStatus.completed)]
      ..items['s'] = [agent('a', '开始')];
    desk.usage['s'] = const UsageUpdated(
      sessionId: 's',
      seq: 1,
      runId: 'r',
      inputTokens: 1,
      outputTokens: 1,
      contextUsedTokens: 1,
      contextLimitTokens: 100,
    );
    int streams = 0;
    desk.answer = (request) {
      final result = switch (request.command) {
        ListPlugins() => PluginList(
          plugins: [
            plugin(enabled: problem != 'disabled', builtin: problem != 'external', failed: problem == 'failed'),
          ],
        ),
        OpenPluginPanel() => PluginPanelOpened(
          streamId: 'panel-${++streams}',
          context: const PluginContext(sessionId: 's'),
        ),
        PluginPanelMessage() || ClosePluginPanel() => const Ok(),
        _ => null,
      };
      return result == null ? null : Response(requestId: request.requestId, result: result);
    };
    final computers = await tester.openChat([desk], find.text('开始'));
    await tester.waitFor(() => computers.all.single.runtimes.isNotEmpty);
    await tester.pump();
    await tester.tapOn(find.byWidgetPredicate((w) => '${w.runtimeType}' == '_UsageButton'));
    await tester.waitFor(() => desk.commands.whereType<ListUsageRequests>().isNotEmpty);
    if (!empty) await tester.show(find.text('查看内容'));
    await tester.pump(const Duration(seconds: 1));
    return desk;
  }

  Future<void> enter(WidgetTester tester, String label) async {
    final button = find.descendant(of: find.byType(UsageSheet), matching: find.text(label));
    await tester.ensureVisible(button);
    await tester.tapOn(button);
    expect(find.byType(UsageSheet), findsNothing);
    expect(find.byType(SessionPanelPage), findsOneWidget);
  }

  Future<Map<String, Object?>> init(WidgetTester tester) async {
    await tester.show(find.byType(WebViewWidget));
    web.send({'type': 'loaded'});
    web.send({'type': 'ready'});
    await tester.pump();
    return web.posts.lastWhere((p) => p['type'] == 'init');
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('选中的请求按会话、运行和时间定位，越界消息不发给电脑，返回直接回对话', (tester) async {
    final desk = await open(tester);
    final column = find.byWidgetPredicate((w) => w is Semantics && (w.properties.label?.contains('输入 21') ?? false));
    await tester.ensureVisible(column);
    await tester.tap(column);
    await tester.pump();
    await enter(tester, '查看内容');
    expect((await init(tester))['target'], target.toJson());
    final command = desk.commands.whereType<OpenPluginPanel>().single;
    expect([command.pluginId, command.viewId, command.sessionId], ['requests', 'requests', 's']);
    for (final bad in [
      {
        'type': 'open',
        'link': {'type': 'url', 'url': 'https://example.com'},
      },
      {
        'type': 'send',
        'id': 1,
        'payload': {'type': 'OpenPluginPanel', 'pluginId': 'terminal'},
      },
      {
        'type': 'send',
        'id': 2,
        'payload': {'type': 'SendTurn', 'sessionId': 's'},
      },
      {'type': 'send', 'id': 3, 'channel': 77, 'payload': locate},
      {
        'type': 'send',
        'id': 4,
        'payload': {
          ...locate,
          'target': {...target.toJson(), 'sessionId': 'other'},
        },
      },
    ]) {
      web.send(bad);
    }
    web.send({'type': 'send', 'id': 5, 'payload': locate});
    await tester.waitFor(() => web.posts.any((p) => p['type'] == 'sent' && p['id'] == 5));
    final sent = desk.commands.whereType<PluginPanelMessage>().single;
    expect(sent.streamId, 'panel-1');
    expect(sent.payload, locate);
    await back(tester);
    expect(find.text('开始'), findsOneWidget);
    expect(web.posts.where((p) => p['type'] == 'back'), isEmpty);
    await tester.waitFor(() => desk.commands.whereType<ClosePluginPanel>().isNotEmpty);
  });

  testWidgets('全部在平板右栏打开，详情返回交给面板，列表返回关页', (tester) async {
    await open(tester, split: true);
    await enter(tester, '全部');
    expect((await init(tester))['target'], isNull);
    expect(tester.getTopLeft(find.byType(SessionPanelPage)).dx, 320);
    final page = tester.widget<SessionPanelPage>(find.byType(SessionPanelPage));
    expect(AppShell.viewing(tester.element(find.byType(SessionPanelPage)), page.computer, 's'), isTrue);
    await back(tester);
    expect(web.posts.last['type'], 'back');
    expect(find.byType(SessionPanelPage), findsOneWidget);
    await tester.tap(find.byTooltip('返回').last);
    await tester.pump();
    expect(web.posts.where((p) => p['type'] == 'back'), hasLength(2));
    web.send({'type': 'close'});
    await tester.pumpAndSettle();
    expect(find.text('开始'), findsOneWidget);
  });

  testWidgets('恢复前台不重复打开，断线重连换通道并恢复选择，不接收旧数据', (tester) async {
    final desk = await open(tester);
    await enter(tester, '全部');
    await init(tester);
    final state = {'selected': '0:k', 'limit': 300};
    web.send({
      'type': 'update',
      'change': {'state': state},
    });
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(desk.commands.whereType<OpenPluginPanel>(), hasLength(1));
    final restore = desk.cut();
    await tester.show(find.textContaining('电脑已离线'));
    restore();
    expect((await init(tester))['state'], state);
    expect(desk.commands.whereType<OpenPluginPanel>(), hasLength(2));
    await tester.waitFor(() => desk.credited.contains('panel-2'));
    for (final id in ['panel-1', 'panel-2']) {
      desk.send(PluginPanelData(streamId: id, payload: {'type': 'reading', 'stream': id}));
    }
    await tester.waitFor(() => web.posts.any((p) => p['type'] == 'message'));
    expect(web.posts.where((p) => p['type'] == 'message').single['payload'], {'type': 'reading', 'stream': 'panel-2'});
  });

  for (final (problem, reason) in [
    ('old', '版本太旧'),
    ('ordinary', '基础中继'),
    ('disabled', '关掉了'),
    ('remote', '另一台电脑'),
    ('external', '版本太旧'),
  ]) {
    testWidgets('保留入口并解释原因 $problem', (tester) async {
      final desk = await open(tester, problem: problem);
      await enter(tester, '全部');
      await tester.show(find.textContaining(reason));
      expect(desk.commands.whereType<OpenPluginPanel>(), isEmpty);
      if (problem == 'disabled') {
        desk.send(PluginUpdated(pluginId: 'requests', plugin: plugin()));
        await init(tester);
        expect(desk.commands.whereType<OpenPluginPanel>(), hasLength(1));
      }
    });
  }

  testWidgets('电脑已离线时缓存的入口保留，连上后自动打开', (tester) async {
    final desk = await open(tester);
    final restore = desk.cut();
    final sheet = tester.widget<UsageSheet>(find.byType(UsageSheet));
    await tester.waitFor(() => !sheet.conversation.live);
    await enter(tester, '查看内容');
    await tester.show(find.textContaining('电脑已离线'));
    restore();
    expect((await init(tester))['target'], {...target.toJson(), 'at': 200});
  });

  testWidgets('面板打开超时可以重试，重载时换通道', (tester) async {
    final desk = await open(tester);
    await enter(tester, '全部');
    await tester.show(find.byType(WebViewWidget));
    await tester.pump(const Duration(seconds: 16));
    await tester.tapOn(find.text('重试'));
    await init(tester);
    web.send({'type': 'loaded'});
    await tester.pump();
    await init(tester);
    expect(desk.commands.whereType<OpenPluginPanel>(), hasLength(3));
  });

  testWidgets('插件上次启动失败时，打开和重试都重新启动它；开着时失败就停下', (tester) async {
    final desk = await open(tester, problem: 'failed');
    await enter(tester, '全部');
    await init(tester);
    expect(desk.commands.whereType<OpenPluginPanel>(), hasLength(1));
    desk.send(PluginUpdated(pluginId: 'requests', plugin: plugin(failed: true)));
    await tester.tapOn(find.text('重试'));
    await init(tester);
    expect(desk.commands.whereType<OpenPluginPanel>(), hasLength(2));
  });

  testWidgets('没有请求时两个入口都不显示', (tester) async {
    await open(tester, empty: true);
    expect(find.byType(UsageSheet), findsOneWidget);
    for (final text in ['全部', '查看内容', '最近的请求']) {
      expect(find.descendant(of: find.byType(UsageSheet), matching: find.text(text)), findsNothing);
    }
  });
}
