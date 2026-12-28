import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/dial.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/vault.dart';
import 'package:tenon_mobile/ui/computer_settings_page.dart';
import 'package:tenon_mobile/ui/connection_notice.dart';
import 'package:tenon_mobile/ui/harness_mark.dart';
import 'package:tenon_mobile/ui/quota_bar.dart';
import 'package:tenon_mobile/ui/runtime_detail_page.dart';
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
  group('3 档额度色与纯函数边界', () {
    test('quotaColor 在浅色、深色和浓淡下严格遵守 0.7 / 0.95 阈值', () async {
      useRealNetwork();
      final appearance = await Appearance.load(Vault());
      for (final (mode, tone, expectedCaution) in [
        (Brightness.light, Tone.soft, LightTokens.statusCaution),
        (Brightness.dark, Tone.soft, DarkTokens.statusCaution),
        (Brightness.dark, Tone.strong, DarkTokens.statusCaution),
      ]) {
        appearance.tone = tone;
        final colors = TenonColors.of(appearance, mode);
        expect(colors.caution, expectedCaution);
        expect(quotaColor(colors, 0.0), colors.normal);
        expect(quotaColor(colors, 0.7), colors.normal);
        expect(quotaColor(colors, 0.71), colors.caution);
        expect(quotaColor(colors, 0.95), colors.caution);
        expect(quotaColor(colors, 0.96), colors.error);
        expect(quotaColor(colors, 1.0), colors.error);
      }
    });

    test('sortRuntimes 排序：可用 → 探测中/未登录/失败 → 未安装', () {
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

  group('设置 3 级结构、Agent 列表与详情页', () {
    Future<FakeDesk> startDesk(WidgetTester tester, {String name = '书房的 Mac'}) async => (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start(name: name);
    }))!;

    Future<Computers> launch(WidgetTester tester, List<FakeDesk> desks) async {
      tester.usePhone();
      final computers = await tester.pairWith(desks);
      await tester.pumpWidget(TenonApp(computers));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        computers.dispose();
        for (final desk in desks) {
          await tester.runAsync(desk.host.close);
        }
      });
      return computers;
    }

    testWidgets('设置两段式分组与 3 级导航（设置 → 电脑页 → Agent 详情）', (tester) async {
      final desk = await startDesk(tester);
      desk.runtimes = [
        _makeRuntime(
          'claude',
          cliVersion: '2.1.0',
          quotaReport: true,
          models: [
            {'id': 'sonnet', 'label': 'Claude Sonnet', 'optionDescriptors': <Object>[]},
          ],
          defaultModelId: 'sonnet',
        ),
      ];
      final computers = await launch(tester, [desk]);
      await tester.waitFor(() => computers.all.single.runtimes.length == desk.runtimes.length);

      await tester.tapOn(find.byTooltip('设置'));
      expect(find.text('此设备'), findsOneWidget);
      expect(find.text('外观'), findsOneWidget);
      expect(find.text('用量统计'), findsNothing);
      expect(find.text('版本'), findsOneWidget);
      expect(find.text('1.2.3 (4)'), findsOneWidget);
      expect(find.text('电脑'), findsOneWidget);
      expect(find.text('书房的 Mac'), findsOneWidget);
      expect(find.text('添加电脑'), findsOneWidget);

      // 点击热区不小于 44px。
      expect(tester.getSize(find.text('外观').hitTestable()).height, greaterThan(0));
      final computerRow = find.ancestor(of: find.text('书房的 Mac'), matching: find.byType(InkWell)).first;
      expect(tester.getSize(computerRow).height, greaterThanOrEqualTo(44));

      // 进入第 2 级：单台电脑页。
      await tester.tapOn(find.text('书房的 Mac'));
      expect(find.byType(ComputerSettingsPage), findsOneWidget);
      expect(find.text('连接信息'), findsOneWidget);
      expect(find.text('Agent'), findsOneWidget);
      await tester.show(find.text('Claude'));
      expect(find.text('移除此电脑'), findsOneWidget);

      // 进入第 3 级：Agent 详情页。
      await tester.tapOn(find.text('Claude'));
      expect(find.byType(RuntimeDetailPage), findsOneWidget);
      expect(find.text('claude/default · v2.1.0'), findsOneWidget);
      expect(find.text('可用模型'), findsOneWidget);
      expect(find.text('Claude Sonnet'), findsOneWidget);
      expect(find.text('默认'), findsOneWidget);

      // 逐级返回。
      await tester.tapOn(find.byTooltip('返回'));
      expect(find.byType(ComputerSettingsPage), findsOneWidget);
      await tester.tapOn(find.byTooltip('返回'));
      expect(find.text('此设备'), findsOneWidget);
    });

    testWidgets('在 Agent 详情里勾选常用模型，存到电脑上，再点一次取消', (tester) async {
      final desk = await startDesk(tester);
      desk.runtimes = [
        _makeRuntime(
          'claude',
          models: [
            for (final id in ['opus', 'sonnet']) {'id': id, 'label': id.toUpperCase(), 'optionDescriptors': <Object>[]},
          ],
        ),
      ];
      final computers = await launch(tester, [desk]);
      await tester.waitFor(() => computers.all.single.runtimes.isNotEmpty);
      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('书房的 Mac'));
      await tester.show(find.text('Claude'));
      await tester.tapOn(find.text('Claude'));
      final toggle = find.byType(Switch).last;
      Iterable<List<String>> saved() => desk.commands.whereType<SetFavoriteModels>().map((command) => command.modelIds);
      await tester.tapOn(toggle);
      await tester.waitFor(() => tester.widget<Switch>(toggle).value);
      expect(saved(), [
        ['sonnet'],
      ]);
      await tester.tapOn(toggle);
      await tester.waitFor(() => !tester.widget<Switch>(toggle).value);
      expect(saved().last, isEmpty);
    });

    testWidgets('电脑页 Agent 列表展示 3 档额度色、剩余量、暂无数据、不支持留空及各异常态，点刷新触发 RefreshRuntime', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final desk = await startDesk(tester);
      desk.runtimes = [
        _makeRuntime('pi-uninstalled', harness: 'pi', status: 'not-installed'),
        _makeRuntime('grok-failed', harness: 'grok', status: 'failed', discoveryError: 'token expired'),
        _makeRuntime('agy-login', harness: 'agy', status: 'not-logged-in'),
        _makeRuntime('codex-discover', harness: 'codex', accountId: 'lab', status: 'discovering'),
        _makeRuntime(
          'claude-ok',
          harness: 'claude',
          accountId: 'low',
          cliVersion: '1.0.0',
          quotaReport: true,
          quotaWindows: [
            {'id': 'w1', 'label': '5h', 'usedRatio': 0.5, 'source': 'query', 'updatedAt': now},
          ],
        ),
        _makeRuntime(
          'claude-warn',
          harness: 'claude',
          accountId: 'warn',
          quotaReport: true,
          quotaWindows: [
            {'id': 'w1', 'label': '5h', 'usedRatio': 0.85, 'source': 'query', 'updatedAt': now},
          ],
        ),
        _makeRuntime(
          'claude-danger',
          harness: 'claude',
          accountId: 'danger',
          quotaReport: true,
          quotaWindows: [
            {'id': 'w1', 'label': '5h', 'usedRatio': 0.97, 'source': 'query', 'updatedAt': now},
          ],
        ),
        _makeRuntime(
          'codex-rem',
          harness: 'codex',
          accountId: 'rem',
          quotaReport: true,
          quotaWindows: [
            {'id': 'w1', 'label': 'credits', 'remaining': 42, 'unit': 'USD', 'source': 'response', 'updatedAt': now},
          ],
        ),
        _makeRuntime('pi-nodata', harness: 'pi', accountId: 'nodata', quotaReport: true),
        _makeRuntime('grok-noquota', harness: 'grok', accountId: 'plain'),
      ];
      final refreshed = <String>[];
      desk.answer = (request) {
        if (request.command case RefreshRuntime(:final runtimeId)) {
          refreshed.add(runtimeId);
          final next = runtimeId == 'agy-login'
              ? _makeRuntime('agy-login', harness: 'agy', status: 'ready', cliVersion: '3.0.0')
              : desk.runtimes.firstWhere((item) => item.id == runtimeId);
          return Response(requestId: request.requestId, result: next);
        }
        return null;
      };

      final computers = await launch(tester, [desk]);
      await tester.waitFor(() => computers.all.single.runtimes.length == desk.runtimes.length);

      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('书房的 Mac'));
      await tester.show(find.text('Claude · low'));

      // 3 档色百分比和 QuotaBar。
      final colors = TenonColors.light;
      Text textOf(String value) => tester.widget<Text>(find.text(value));
      expect(textOf('50%').style?.color, colors.link);
      expect(textOf('85%').style?.color, colors.caution);
      expect(textOf('97%').style?.color, colors.error);
      expect(find.byType(QuotaBar), findsNWidgets(3));

      // 剩余量、暂无数据（仅 pi-nodata 一处，grok-noquota 留空不显示）。
      expect(find.text('剩余 42 USD'), findsOneWidget);
      expect(find.text('暂无数据'), findsOneWidget);

      // 滚动检查异常态与未安装排在末尾。
      final list = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.text('Pi · default'), 200, scrollable: list);
      expect(find.text('未登录'), findsOneWidget);
      expect(find.text('token expired'), findsOneWidget);
      expect(find.text('未安装'), findsOneWidget);

      // 未登录橙点、失败红点。
      final dots = tester.widgetList<Dot>(find.byType(Dot)).map((dot) => dot.color).toList();
      expect(dots, contains(colors.waitingDot));
      expect(dots, contains(colors.error));

      // 回到顶部点“刷新”，验证调用了 RefreshRuntime 且状态实时更新（列表含 probing 动画，不用 pumpAndSettle）。
      await tester.drag(list, const Offset(0, 800));
      await tester.pump(const Duration(seconds: 1));
      await tester.tapOn(find.text('刷新'));
      await tester.waitFor(() => refreshed.length == desk.runtimes.length);
      await tester.show(find.text('v3.0.0'));
    });

    testWidgets('电脑离线时不展示假 Agent 数据，显示离线提示', (tester) async {
      final desk = await startDesk(tester);
      desk.runtimes = [_makeRuntime('claude', cliVersion: '1.0.0')];
      final computers = await launch(tester, [desk]);
      await tester.waitFor(() => computers.all.single.runtimes.length == desk.runtimes.length);

      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('书房的 Mac'));
      await tester.show(find.text('Claude'));

      await tester.runAsync(() async {
        await desk.host.close();
        await desk.host.sockets.last.close();
      });
      await tester.show(find.text('连上这台电脑后可查看 Agent 状态和额度。'));
      expect(find.text('Claude'), findsNothing);
      expect(find.text('刷新'), findsNothing);
    });

    testWidgets('Agent 详情页按需刷新额度、仅点击时检查更新、支持原生更新与失败展开原始报错、手动更新展示指引', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final desk = await startDesk(tester);
      var quotaRefreshes = 0;
      var updateChecks = 0;
      var updateRuns = 0;
      var failUpdate = false;
      var manualMode = false;

      final claude = _makeRuntime(
        'claude',
        cliVersion: '1.0.0',
        quotaReport: true,
        refreshQuota: true,
        checkCliUpdate: true,
        updateCli: true,
        quotaWindows: [
          {
            'id': 'w0',
            'label': '日窗口',
            'usedRatio': 0.5,
            'resetsAt': now + 7200 * 1000,
            'source': 'query',
            'updatedAt': now,
          },
          {
            'id': 'w1',
            'label': '5 小时窗口',
            'usedRatio': 0.72,
            'resetsAt': now + 3600 * 1000,
            'source': 'query',
            'updatedAt': now,
          },
        ],
        models: [
          {'id': 'opus', 'label': 'Claude Opus', 'optionDescriptors': <Object>[]},
          {'id': 'sonnet', 'label': 'Claude Sonnet', 'optionDescriptors': <Object>[]},
        ],
        defaultModelId: 'sonnet',
      );
      final passive = _makeRuntime('codex', cliVersion: '0.5.0', quotaReport: true);
      final unsupported = _makeRuntime('pi', cliVersion: '0.1.0');
      desk.runtimes = [claude, passive, unsupported];

      desk.answer = (request) {
        switch (request.command) {
          case RefreshQuota(:final runtimeId):
            quotaRefreshes++;
            return Response(
              requestId: request.requestId,
              result: _makeRuntime(
                runtimeId,
                cliVersion: '1.0.0',
                quotaReport: true,
                refreshQuota: true,
                checkCliUpdate: true,
                updateCli: true,
                quotaWindows: [
                  {
                    'id': 'w1',
                    'label': '5 小时窗口',
                    'usedRatio': 0.96,
                    'resetsAt': now + 3600 * 1000,
                    'source': 'query',
                    'updatedAt': now,
                  },
                ],
                models: const [
                  {'id': 'opus', 'label': 'Claude Opus', 'optionDescriptors': <Object>[]},
                  {'id': 'sonnet', 'label': 'Claude Sonnet', 'optionDescriptors': <Object>[]},
                ],
                defaultModelId: 'sonnet',
              ),
            );
          case CheckRuntimeUpdate(:final runtimeId):
            updateChecks++;
            return Response(
              requestId: request.requestId,
              result: RuntimeUpdateInfo(
                runtimeId: runtimeId,
                currentVersion: '1.0.0',
                latestVersion: '1.2.0',
                canUpdate: !manualMode,
                method: manualMode ? RuntimeUpdateInfoMethod.manual : RuntimeUpdateInfoMethod.native,
                instructions: manualMode ? 'brew upgrade claude' : null,
              ),
            );
          case UpdateRuntime(:final runtimeId):
            updateRuns++;
            if (failUpdate) {
              return Error(
                requestId: request.requestId,
                error: const CommandError(code: 'UpdateFailed', message: 'npm ERR! EACCES permission denied'),
              );
            }
            return Response(
              requestId: request.requestId,
              result: _makeRuntime(
                runtimeId,
                cliVersion: '1.2.0',
                quotaReport: true,
                refreshQuota: true,
                checkCliUpdate: true,
                updateCli: true,
              ),
            );
          default:
            return null;
        }
      };

      final computers = await launch(tester, [desk]);
      await tester.waitFor(() => computers.all.single.runtimes.length == desk.runtimes.length);

      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('书房的 Mac'));
      await tester.tapOn(find.text('Claude'));

      // 进入详情页绝不自动调 CheckRuntimeUpdate，且详情页 3 档数值色同步生效。
      await tester.pump(const Duration(milliseconds: 200));
      expect(updateChecks, 0);
      expect(tester.widget<Text>(find.text('已用 50%')).style?.color, TenonColors.light.link);
      expect(tester.widget<Text>(find.text('已用 72%')).style?.color, TenonColors.light.caution);

      // 主动刷新额度。
      await tester.tapOn(find.text('刷新额度'));
      await tester.waitFor(() => quotaRefreshes == 1);
      await tester.show(find.text('已用 96%'));
      expect(tester.widget<Text>(find.text('已用 96%')).style?.color, TenonColors.light.error);

      // 点击检查更新 -> 查到新版 -> 先测更新失败展开原始报错。
      failUpdate = true;
      await tester.tapOn(find.text('检查更新'));
      await tester.waitFor(() => updateChecks == 1);
      await tester.show(find.text('有新版 v1.2.0（当前 v1.0.0）'));
      expect(find.text('更新'), findsOneWidget);

      await tester.tapOn(find.text('更新'));
      await tester.waitFor(() => updateRuns == 1);
      await tester.show(find.text('更新失败，报错原文'));
      expect(find.textContaining('EACCES permission denied'), findsOneWidget);

      // 再测更新成功。
      failUpdate = false;
      await tester.tapOn(find.text('更新'));
      await tester.waitFor(() => updateRuns == 2);
      await tester.show(find.text('已更新到 v1.2.0'));

      // 再测手动更新指引。
      manualMode = true;
      await tester.tapOn(find.text('检查更新'));
      await tester.waitFor(() => updateChecks == 2);
      await tester.show(find.text('brew upgrade claude'));
      expect(find.text('更新'), findsNothing);

      // 返回检查被动上报和不支持的说明。
      await tester.tapOn(find.byTooltip('返回'));
      await tester.tapOn(find.text('Codex'));
      await tester.show(find.text('额度在对话调用时被动上报，不支持手动刷新。'));
      expect(find.text('此 Agent 不支持检查更新。'), findsOneWidget);

      await tester.tapOn(find.byTooltip('返回'));
      await tester.tapOn(find.text('Pi'));
      await tester.show(find.text('此 Agent 不支持额度查看。'));
    });

    testWidgets('Cursor 详情显示安装页、登录命令和探测后的额度', (tester) async {
      final desk = await startDesk(tester);
      desk.runtimes = [_makeRuntime('cursor', status: 'not-installed')];
      final states = [
        _makeRuntime('cursor', status: 'not-logged-in'),
        _makeRuntime(
          'cursor',
          quotaReport: true,
          quotaWindows: [
            {'id': 'monthly', 'label': '每月', 'usedRatio': 0.75, 'source': 'response', 'updatedAt': 1},
          ],
        ),
      ];
      desk.answer = (request) {
        if (request.command case RefreshRuntime(runtimeId: 'cursor')) {
          return Response(requestId: request.requestId, result: states.removeAt(0));
        }
        return null;
      };
      final computers = await launch(tester, [desk]);
      await tester.waitFor(() => computers.all.single.runtimes.isNotEmpty);
      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('书房的 Mac'));
      await tester.tapOn(find.text('Cursor'));
      expect(find.descendant(of: find.byType(HarnessMark), matching: find.byType(CustomPaint)), findsOneWidget);
      await tester.show(find.textContaining('https://cursor.com/cli'));
      await tester.tapOn(find.text('重新探测'));
      await tester.show(find.textContaining('cursor-agent login'));
      await tester.tapOn(find.text('重新探测'));
      await tester.show(find.text('每月'));
      expect(find.text('已用 75%'), findsOneWidget);
    });

    testWidgets('详情页展示未安装/未登录/失败提示，点重新探测调用 RefreshRuntime 并实时更新', (tester) async {
      final desk = await startDesk(tester);
      desk.runtimes = [
        _makeRuntime('claude', status: 'not-logged-in'),
        _makeRuntime('codex', status: 'not-installed'),
        _makeRuntime('grok', status: 'failed', discoveryError: 'cli crashed'),
      ];
      var redetected = 0;
      desk.answer = (request) {
        if (request.command case RefreshRuntime(runtimeId: 'claude')) {
          redetected++;
          return Response(
            requestId: request.requestId,
            result: _makeRuntime('claude', status: 'ready', cliVersion: '2.0.0'),
          );
        }
        return null;
      };
      final computers = await launch(tester, [desk]);
      await tester.waitFor(() => computers.all.single.runtimes.length == desk.runtimes.length);

      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('书房的 Mac'));

      // 未登录 -> 详情页提示并点重新探测变为可用。
      await tester.tapOn(find.text('Claude'));
      await tester.show(find.textContaining('尚未登录或登录已失效'));
      final redetectButton = find.ancestor(of: find.text('重新探测'), matching: find.byType(TextButton));
      expect(tester.getSize(redetectButton).height, greaterThanOrEqualTo(44));
      await tester.tapOn(find.text('重新探测'));
      await tester.waitFor(() => redetected == 1);
      await tester.show(find.text('可用'));
      expect(find.text('claude/default · v2.0.0'), findsOneWidget);

      // 失败详情显示原文。
      await tester.tapOn(find.byTooltip('返回'));
      await tester.tapOn(find.text('Grok'));
      await tester.show(find.text('cli crashed'));

      // 未安装详情显示安装提示，且不显示额度卡和更新卡。
      await tester.tapOn(find.byTooltip('返回'));
      await tester.tapOn(find.text('Codex'));
      await tester.show(find.textContaining('没有找到 codex'));
      expect(find.text('额度'), findsNothing);
      expect(find.text('程序更新'), findsNothing);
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
