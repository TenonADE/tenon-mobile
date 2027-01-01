import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/dial.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/vault.dart';
import 'package:tenon_mobile/ui/quota_bar.dart';
import 'package:tenon_mobile/ui/runtime_info.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/tokens.gen.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'fake_relay.dart';

Runtime _makeRuntime(
  String id, {
  String? harness,
  String accountId = 'default',
  String? status = 'ready',
  String? cliVersion,
  String? discoveryError,
  bool quotaReport = false,
  bool refreshQuota = false,
  bool checkCliUpdate = false,
  bool updateCli = false,
  List<Map<String, Object?>>? quotaWindows,
  List<Map<String, Object?>>? models,
  String? defaultModelId,
}) => Runtime.fromJson({
  'type': 'Runtime',
  'id': id,
  'deviceId': 'host',
  'harness': harness ?? id,
  'accountId': accountId,
  'discoveryStatus': ?status,
  'cliVersion': ?cliVersion,
  'discoveryError': ?discoveryError,
  if (quotaWindows != null) 'quota': {'windows': quotaWindows},
  'defaultModelId': ?defaultModelId,
  'models': models ?? const [],
  'capabilities': {
    for (final name in [
      'resume',
      'steer',
      'sessionMcp',
      'disableBuiltinTools',
      'nativeRemoteExec',
      'permissionRequest',
      'subSessions',
      'usageReport',
      'reasoning',
      'plan',
      'planMode',
      'subagents',
      'fork',
      'contextCompaction',
      'imageInput',
    ])
      name: false,
    'quotaReport': quotaReport,
    'refreshQuota': refreshQuota,
    'checkCliUpdate': checkCliUpdate,
    'updateCli': updateCli,
    'permissionModes': const <String>[],
  },
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('3 档额度色与纯函数边界', () {
    test('quotaColor 在浅色、深色和浓淡下严格遵守 0.7 / 0.95 阈值', () async {
      useRealNetwork();
      final appearance = await Appearance.load(Vault());
      for (final (theme, accent, mode, tone, expectedCaution) in [
        ('plain', null, Brightness.light, Tone.soft, LightTokens.statusCaution),
        ('mint', null, Brightness.dark, Tone.soft, DarkTokens.statusCaution),
        ('amber', const Color(0xff8462ff), Brightness.dark, Tone.strong, DarkTokens.statusCaution),
      ]) {
        appearance
          ..theme = theme
          ..accent = accent
          ..tone = tone;
        final colors = TenonColors.of(appearance, mode);
        expect(colors.caution, expectedCaution);
        expect(quotaColor(colors, 0.0), colors.accent);
        expect(quotaColor(colors, 0.7), colors.accent);
        expect(quotaColor(colors, 0.71), colors.caution);
        expect(quotaColor(colors, 0.95), colors.caution);
        expect(quotaColor(colors, 0.96), colors.error);
        expect(quotaColor(colors, 1.0), colors.error);
      }
    });

    test('sortRuntimes 排序：可用 → 检测中/未登录/失败 → 未安装', () {
      final list = [
        _makeRuntime('pi', status: 'not-installed'),
        _makeRuntime('grok', status: 'failed', discoveryError: 'boom'),
        _makeRuntime('codex', status: 'not-logged-in'),
        _makeRuntime('agy', status: 'discovering'),
        _makeRuntime('claude', status: 'ready'),
      ];
      expect(sortRuntimes(list).map((item) => item.id).toList(), ['claude', 'grok', 'codex', 'agy', 'pi']);
    });

    test('runtimeDisplayName 首字母大写，多账号或非 default 账号拼接 accountId', () {
      final singleDefault = _makeRuntime('r1', harness: 'claude', accountId: 'default');
      final singleCustom = _makeRuntime('r2', harness: 'codex', accountId: 'work');
      final multiA = _makeRuntime('r3', harness: 'pi', accountId: 'default');
      final multiB = _makeRuntime('r4', harness: 'pi', accountId: 'team');
      final all = [singleDefault, singleCustom, multiA, multiB];

      expect(runtimeDisplayName(singleDefault, all), 'Claude');
      expect(runtimeDisplayName(singleCustom, all), 'Codex · work');
      expect(runtimeDisplayName(multiA, all), 'Pi · default');
      expect(runtimeDisplayName(multiB, all), 'Pi · team');
    });

    test('mostUrgentQuotaWindow 优先取 usedRatio 最大者，否则取 remaining', () {
      final now = DateTime.now().millisecondsSinceEpoch;
      final w1 = QuotaWindow(id: 'a', label: '5h', usedRatio: 0.4, source: QuotaWindowSource.query, updatedAt: now);
      final w2 = QuotaWindow(id: 'b', label: '7d', usedRatio: 0.92, source: QuotaWindowSource.query, updatedAt: now);
      final w3 = QuotaWindow(
        id: 'c',
        label: 'credits',
        remaining: 15,
        unit: 'USD',
        source: QuotaWindowSource.response,
        updatedAt: now,
      );
      expect(mostUrgentQuotaWindow([w1, w2, w3])?.id, 'b');
      expect(mostUrgentQuotaWindow([w3])?.id, 'c');
      expect(mostUrgentQuotaWindow(const []), isNull);
    });
  });

  test('切换连接途径（open -> open）后重新订阅 Agent 列表，继续接收 RuntimeUpdated 推送', () async {
    useRealNetwork();
    final host = await FakeHost.start();
    final relay = await FakeRelay.start()
      ..upstream = host.address;
    final computers = await Computers.load();
    addTearDown(() async {
      computers.dispose();
      await relay.close();
      await host.close();
    });

    final initial = _makeRuntime('claude', cliVersion: '1.0.0', quotaReport: true);
    final subscriptions = <bool?>[];
    host.onMessage = (message, send) {
      if (message is Hello) {
        return send(const Welcome(versions: protocolVersions, version: 4, features: PeerFeatures(hostRoutes: true)));
      }
      if (message case Request(:final requestId, :final command)) {
        final result = switch (command) {
          ListRuntimes(:final subscribe) => () {
            subscriptions.add(subscribe);
            return ListRuntimesResult(runtimes: [initial]);
          }(),
          ListProjects() => const ListProjectsResult(projects: []),
          ListSessions() => const ListSessionsResult(sessions: []),
          _ => const Ok(),
        };
        send(Response(requestId: requestId, result: result));
      }
    };

    await computers.pair(host.link(addresses: []) + relay.query);
    final computer = computers.all.single;
    await until(() => computer.status == ConnectionStatus.open && computer.client.transport == Transport.relay);
    await until(() => subscriptions.length == 1 && computer.runtimeById('claude')?.cliVersion == '1.0.0');

    // 收到直连地址后从 relay 切到直连（open -> open），必须在新连接上重新订阅 Agent 目录。
    host.push(HostRoutes(addresses: [host.address], relay: relay.route));
    await until(() => computer.client.transport == Transport.direct);
    await until(() => subscriptions.length == 2);
    expect(subscriptions, [true, true]);

    // 切换途径后电脑在当前连接上推送 RuntimeUpdated，手机应实时更新。
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = _makeRuntime(
      'claude',
      cliVersion: '2.0.0',
      quotaReport: true,
      quotaWindows: [
        {'id': 'w1', 'label': '5h', 'usedRatio': 0.88, 'source': 'query', 'updatedAt': now},
      ],
    );
    host.push(RuntimeUpdated(runtime: updated));
    await until(() => computer.runtimeById('claude')?.cliVersion == '2.0.0');
    expect(computer.runtimeById('claude')?.quota?.windows.single.usedRatio, 0.88);
  });
}
