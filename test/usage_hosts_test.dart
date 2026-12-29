import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/usage_cache.dart';
import 'package:tenon_mobile/state/usage_hosts.dart';
import 'package:tenon_mobile/state/vault.dart';
import 'package:tenon_mobile/ui/usage_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_link.dart';

PluginInfo usage({bool enabled = true, bool builtin = true, String entry = 'ui/multi-host.html'}) => PluginInfo(
  builtin: builtin,
  enabled: enabled,
  status: enabled ? PluginInfoStatus.idle : PluginInfoStatus.disabled,
  manifest: PluginManifest(
    id: 'usage',
    name: 'Usage',
    version: '0.1.0',
    api: 1,
    entry: 'main.js',
    contributes: PluginContributions(
      pages: [PluginPage(id: 'usage', title: 'Usage', icon: PluginIcon.chart, kind: PluginPageKind.web, entry: entry)],
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('tenon-usage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
  });
  tearDown(() => folder.delete(recursive: true));

  test('按电脑恢复最后完整的用量，移除和写入同时发生也不会留下文件', () async {
    final vault = Vault();
    final a = UsageCache(vault, 'a');
    final b = UsageCache(vault, 'b');
    final snapshot = UsageSnapshot(
      1,
      123,
      {'3': 'x'},
      {
        '3': ['data'],
      },
    );
    await a.save(snapshot);
    await b.save(snapshot);
    final restored = UsageCache(vault, 'a');
    await restored.ready;
    expect(restored.value?.toJson(), snapshot.toJson());
    final saving = a.save(snapshot);
    await a.remove();
    await saving;
    final removed = UsageCache(vault, 'a');
    await removed.ready;
    expect(removed.value, isNull);
    expect(folder.listSync().single.path, endsWith(b.name));
  });

  test('内置用量页的脚本与 CSP 里的哈希一致', () {
    final html = File('assets/usage.html').readAsStringSync();
    final script = RegExp('<script>(.*?)</script>', dotAll: true).firstMatch(html)![1]!;
    expect(html, contains("script-src 'sha256-${base64.encode(sha256.convert(utf8.encode(script)).bytes)}'"));
  });

  test('焦点在内置页面时继续刷新，页面被覆盖或应用在后台时停刷', () {
    for (final state in AppLifecycleState.values) {
      expect(usageVisible(true, state), state == AppLifecycleState.resumed || state == AppLifecycleState.inactive);
      expect(usageVisible(false, state), isFalse);
    }
  });
  group('用量插件通道', () {
    final events = <Map<String, Object?>>[];
    late UsageHosts hosts;
    late DaemonClient client;
    late FakeLink link;
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));
    List<Map<String, Object?>> published() => (events.lastWhere((e) => e['type'] == 'hosts')['hosts'] as List).cast();
    UsageComputer current() => (id: 'a', name: '工作站', online: true, panels: client.panels);

    Future<void> connect() async {
      link = FakeLink();
      client.start();
      await settle();
      link.receive(
        const Welcome(
          versions: protocolVersions,
          version: 4,
          features: PeerFeatures(plugins: true, pluginPanels: true),
        ),
      );
      await settle();
      hosts.sync([current()]);
      await settle();
      link.reply<ListPlugins>(PluginList(plugins: [usage()]));
      await settle();
    }

    Future<int> open() async {
      link.reply<OpenPluginPanel>(const PluginPanelOpened(streamId: 'stream', context: PluginContext()));
      await settle();
      return published().single['channel']! as int;
    }

    setUp(() async {
      events.clear();
      hosts = UsageHosts(Vault())..attach(events.add, OpenPluginPanelLocale.zh);
      client = DaemonClient(
        dial: directOnly(() async => link),
        onStatus: (_, _) {},
        onListChanged: (_) {},
        onActivities: (_) {},
        onRoutes: (_) {},
      );
      await connect();
    });
    tearDown(() {
      hosts.dispose();
      client.close();
    });

    test('压缩块收完补额度，禁止让电脑更新价格，移除时关闭通道', () async {
      expect((link.request<OpenPluginPanel>().command as OpenPluginPanel).pluginId, 'usage');
      final channel = await open();
      final credits = link.sent.whereType<Credit>();
      expect(credits.single.credit, 4);
      final sent = hosts.receive({
        'type': 'send',
        'id': 7,
        'channel': channel,
        'payload': {'type': 'query', 'id': 1, 'since': 0},
      });
      final command = link.request<PluginPanelMessage>().command as PluginPanelMessage;
      expect(command.streamId, 'stream');
      link.reply<PluginPanelMessage>(const Ok());
      await sent;
      expect(events.last, {'type': 'sent', 'id': 7});
      expect((command.payload as Map)['days'], isEmpty);
      link.receive(
        PluginPanelData(streamId: 'stream', payload: {'type': 'done', 'id': (command.payload as Map)['id']}),
      );
      await settle();
      expect(events.last['type'], 'message');
      expect(events.last['channel'], channel);
      expect(credits.length, 2);
      await hosts.receive({'type': 'received', 'channel': channel});
      expect(credits.last.credit, 1);
      await hosts.receive({
        'type': 'send',
        'id': 8,
        'channel': channel,
        'payload': {'type': 'updatePrices'},
      });
      expect(events.last['error'], isNotNull);
      expect(link.sent.whereType<Request>().where((r) => r.command is PluginPanelMessage), hasLength(1));
      hosts.sync([]);
      expect(published(), isEmpty);
      expect((link.request<ClosePluginPanel>().command as ClosePluginPanel).streamId, 'stream');
    });

    Future<void> query(int channel, int id, {bool? refresh}) => hosts.receive({
      'type': 'send',
      'id': id,
      'channel': channel,
      'payload': {'type': 'query', 'id': id, 'since': 0, 'refresh': ?refresh},
    });
    Map request() => (link.request<PluginPanelMessage>().command as PluginPanelMessage).payload as Map;
    void data(Map payload) =>
        link.receive(PluginPanelData(streamId: 'stream', payload: {'id': request()['id'], ...payload}));
    Iterable<Map> messages(String type) =>
        events.where((e) => e['type'] == 'message').map((e) => e['payload'] as Map).where((e) => e['type'] == type);
    void scan() => data({'type': 'scan', 'at': 123, 'running': false, 'done': 0, 'total': 0, 'failed': 0});
    void block(int day, String value) => data({
      'type': 'blocks',
      'blocks': [
        {'day': day, 'data': value},
      ],
    });

    test('首读退出后接续同一请求，断线丢弃半批，重连按日期补写，旧版回全量', () async {
      final channel = await open();
      final first = query(channel, 1);
      link.reply<PluginPanelMessage>(const Ok());
      await first;
      scan();
      block(1, 'first');
      await settle();
      hosts.detach(events.add);
      hosts.attach(events.add, OpenPluginPanelLocale.zh);
      hosts.sync([current()]);
      await query(channel, 7);
      expect(link.sent.whereType<Request>().where((r) => r.command is PluginPanelMessage), hasLength(1));
      block(2, 'second');
      data({
        'type': 'done',
        'days': {'1': 'x', '2': 'y'},
      });
      await settle();
      expect(messages('batch').expand((m) => [m['data'], ...?m['more'] as List?]), ['first', 'second']);
      expect(messages('done').single['id'], 7);
      final partial = query(channel, 8, refresh: true);
      expect(request()['days'], {'1': 'x', '2': 'y'});
      link.reply<PluginPanelMessage>(const Ok());
      await partial;
      block(1, 'discard');
      await settle();
      client.close();
      hosts.sync([(id: 'a', name: '工作站', online: false, panels: null)]);
      await settle();
      events.removeWhere((e) => e['type'] != 'hosts');
      await query(published().single['channel']! as int, 9);
      expect(messages('batch').expand((m) => [m['data'], ...?m['more'] as List?]), ['first', 'second']);
      expect(messages('scan').single['at'], 123);
      await connect();
      final next = await open();
      await query(next, 10);
      final refresh = query(next, 11, refresh: true);
      expect(request()['days'], {'1': 'x', '2': 'y'});
      expect(request().containsKey('revision'), isFalse);
      link.reply<PluginPanelMessage>(const Ok());
      await refresh;
      for (var i = 0; i < 4; i++) {
        await hosts.receive({'type': 'received', 'channel': next});
      }
      scan();
      block(1, 'changed');
      data({
        'type': 'done',
        'days': {'1': 'z', '2': 'y'},
      });
      await settle();
      expect(messages('done').last['replaceDays'], [1]);
      expect(messages('batch').last['data'], 'changed');
      final legacy = query(next, 12, refresh: true);
      link.reply<PluginPanelMessage>(const Ok());
      await legacy;
      for (var i = 0; i < 4; i++) {
        await hosts.receive({'type': 'received', 'channel': next});
      }
      data({'type': 'batch', 'data': 'legacy'});
      data({'type': 'done', 'revision': 0});
      await settle();
      expect(messages('done').last.containsKey('replaceDays'), isFalse);
      expect(messages('batch').last['data'], 'legacy');
      await hosts.remove('a');
      expect(folder.listSync(), isEmpty);
    });

    test('平板切到用量后返回，其他面板的订阅还在', () async {
      await open();
      final panels = client.panels!;
      final second = panels.watch();
      link.reply<ListPlugins>(PluginList(plugins: [usage()]));
      await second;
      hosts.dispose();
      bool stopped() => (link.request<ListPlugins>().command as ListPlugins).subscribe == false;
      expect(stopped(), isFalse);
      panels.unwatch();
      expect(stopped(), isTrue);
    });

    test('断线和换连接不重放旧请求，退出后才完成的打开要关闭', () async {
      final old = await open();
      client.close();
      hosts.sync([(id: 'a', name: '工作站', online: false, panels: null)]);
      expect(published().single['status'], 'offline');
      await connect();
      final next = await open();
      expect(old, isNot(next));
      await hosts.receive({
        'type': 'send',
        'channel': old,
        'id': 9,
        'payload': {'type': 'query'},
      });
      expect(events.last['error'], isNotNull);
      expect(link.sent.whereType<Request>().where((r) => r.command is PluginPanelMessage), isEmpty);
      client.close();
      await connect();
      hosts.dispose();
      link.reply<OpenPluginPanel>(const PluginPanelOpened(streamId: 'late', context: PluginContext()));
      await settle();
      expect((link.request<ClosePluginPanel>().command as ClosePluginPanel).streamId, 'late');
    });

    test('在线电脑停用后移除数据，重新启用分配新通道，旧版与非内置插件不接入', () async {
      final old = await open();
      Future<void> update(PluginInfo plugin) async {
        link.receive(PluginUpdated(pluginId: 'usage', plugin: plugin));
        await settle();
      }

      await update(usage(enabled: false));
      expect(published().single['status'], 'disabled');
      expect(published().single['channel'], isNull);
      await update(usage(entry: 'ui/panel.html'));
      expect(published().single['status'], 'outdated');
      await update(usage(builtin: false));
      expect(published().single['status'], 'disabled');
      await update(usage());
      expect(await open(), isNot(old));
      hosts.sync([current(), (id: 'old', name: '旧电脑', online: true, panels: null)]);
      expect(published().last['status'], 'outdated');
    });
  });
}
