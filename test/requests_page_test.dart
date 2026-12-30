import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/requests_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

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

  test('只接收轮次列表和展开操作；桌面的内容查询一律拒绝', () {
    for (final payload in <Map<String, Object?>>[
      {'type': 'list', 'limit': 20},
      {'type': 'expand', 'key': 't', 'open': true},
      {'type': 'expand', 'key': 't', 'open': false},
    ]) {
      expect(requestAllowed(payload), isTrue);
      expect(requestAllowed({...payload, 'sessionId': 'other'}), isFalse);
    }
    for (final payload in <Map<String, Object?>>[
      {'type': 'list', 'limit': 99999},
      {'type': 'expand', 'key': '', 'open': true},
      {'type': 'detail', 'id': 1, 'key': 'a', 'brief': true},
      {'type': 'items', 'id': 4, 'key': 'a', 'section': 'output', 'from': 0},
      {'type': 'text', 'id': 5, 'key': 'a', 'section': 'history', 'from': 0, 'index': 0},
      {'type': 'line', 'id': 6, 'source': 0, 'file': 0, 'line': 1, 'from': 0},
      {'type': 'search', 'id': 7, 'key': 'a', 'query': 'x'},
      {'type': 'diff', 'id': 8, 'key': 'a'},
      {'type': 'reveal', 'id': 9, 'key': 'a'},
    ]) {
      expect(requestAllowed(payload), isFalse);
    }
  });
}
