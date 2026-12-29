import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/terminal_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'fake_desk.dart';
import 'fake_webview.dart';
import 'items.dart';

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
        requires: PluginPanelRequires.project,
        entry: 'ui/index.html',
      ),
    ],
  ),
);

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

  // 网页发来的消息由页面分派，这道关只有打开页面才测得到。
  testWidgets('拒绝网页串台、改剪贴板、打开越界网址和伪造的操作', (tester) async {
    final browser = FakeBrowser();
    UrlLauncherPlatform.instance = browser;
    final web = FakeWebView();
    WebViewPlatform.instance = web;
    addTearDown(() => rootBundle.evict('assets/terminal.html'));
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..pluginPanels = true
      ..sessions = [session('s', title: '主对话')]
      ..items['s'] = [agent('reply', '已完成')]
      ..answer = (request) {
        final result = switch (request.command) {
          ListPlugins() => const PluginList(
            plugins: [PluginInfo(builtin: true, enabled: true, status: PluginInfoStatus.idle, manifest: _manifest)],
          ),
          OpenPluginPanel() => const PluginPanelOpened(
            streamId: 'term',
            context: PluginContext(sessionId: 's', cwd: '/project/tree'),
          ),
          _ => null,
        };
        return result == null ? null : Response(requestId: request.requestId, result: result);
      };
    final computers = await tester.openChat([desk], find.text('已完成'));
    await tester.waitFor(() => computers.all.single.projects.isNotEmpty);
    await tester.tapOn(find.byTooltip('更多'));
    await tester.tapOn(find.text('终端'));
    await tester.show(find.byType(WebViewWidget));

    Iterable<PluginPanelMessage> sent() => desk.commands.whereType<PluginPanelMessage>();
    void send(Object payload) => web.send({'type': 'send', 'id': 1, 'payload': payload});
    web
      ..send({'type': 'loaded'})
      ..send({'type': 'ready'});
    send(_input);
    send(_start);
    await tester.waitFor(() => desk.credited.contains('term') && sent().isNotEmpty);
    desk.send(
      const PluginPanelData(
        streamId: 'term',
        payload: {
          'type': 'state',
          'terminalId': '76543210-0000-4000-a000-123456789abc',
          'title': 'shell',
          'busy': false,
        },
      ),
    );
    await tester.show(find.byTooltip('切换终端'));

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
      {
        'type': 'update',
        'change': {
          'state': {'terminalId': 'other'},
        },
      },
      {'type': 'url', 'url': 'https://bad.example', 'streamId': 'other'},
      {'type': 'url', 'url': 'javascript:alert(1)'},
      {'type': 'send', 'id': 1, 'sessionId': 'other', 'payload': _input},
      for (final id in [-1, 0, 2147483648, '1']) {'type': 'send', 'id': id, 'payload': _input},
    ]) {
      web.send(bad);
    }
    send(_start);
    send({..._input, 'streamId': 'other'});
    send({'type': 'SendTurn', 'sessionId': 'other'});
    web.send({'type': 'url', 'url': 'https://example.org/path'});
    send(_input);
    await tester.waitFor(() => sent().length >= 2);
    expect([for (final message in sent()) message.payload], [_start, _input]);
    expect(copies, isEmpty);
    expect(browser.opened, ['https://example.org/path']);
  });
}
