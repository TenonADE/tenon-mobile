import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/dial.dart';
import 'package:tenon_mobile/state/batch_draft.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/vault.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_host.dart';
import 'fake_link.dart';
import 'fake_relay.dart';
import 'items.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late FakeHost host;
  late Computers computers;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    host = await FakeHost.start();
    computers = await Computers.load();
  });
  tearDown(() async {
    computers.dispose();
    await host.close();
  });

  Matcher failsWith(PairingFailure failure) => throwsA(failure);

  test('配对后保存电脑，重新启动时用同一身份免配对重连', () async {
    host.onMessage = (message, send) {
      if (message is Hello) send(const Welcome(versions: protocolVersions, version: 4));
    };
    await computers.pair('  ${host.link()}\n');
    expect(computers.all.single.host.name, '书房的 Mac');
    computers.dispose();

    computers = await Computers.load();
    final computer = computers.all.single;
    await until(() => computer.status == ConnectionStatus.open);
    expect(host.clients.toSet().single, matches(RegExp(r'^mobile-[0-9a-f]{24}$')));
  });

  group('网页版', () {
    late Directory folder;
    Future<Map<String, String>> stored() => const FlutterSecureStorage().readAll();
    setUp(() async {
      computers.dispose();
      folder = Directory.systemTemp.createTempSync();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => folder.path,
      );
      FlutterSecureStorage.setMockInitialValues({});
      computers = await Computers.load(askToSave: true);
    });
    tearDown(() => folder.deleteSync(recursive: true));

    test('没同意保存时不写入任何内容，重新打开要重新配对', () async {
      await computers.pair(host.link());
      await computers.appearance.useImage(Uint8List.fromList([1]));
      computers.view.computer = computers.all.single.host.id;
      expect(computers.vault.keeps, isFalse);
      expect(await stored(), isEmpty);
      expect(folder.listSync(), isEmpty);
      computers.dispose();

      computers = await Computers.load(askToSave: true);
      expect(computers.all, isEmpty);
    });

    test('另一个标签页保存或移除电脑后，这一页要重新载入', () async {
      final other = await Computers.load(askToSave: true);
      addTearDown(other.dispose);
      Future<bool> outdated() => other.vault.outdated([for (final computer in other.all) computer.host]);
      expect(await outdated(), isFalse);

      await computers.pair(host.link(), keep: true);
      expect(await outdated(), isTrue);
      expect(await computers.vault.outdated([computers.all.single.host]), isFalse);

      final reloaded = await Computers.load(askToSave: true);
      addTearDown(reloaded.dispose);
      await computers.remove(computers.all.single);
      expect(await reloaded.vault.outdated([reloaded.all.single.host]), isTrue);
    });

    test('同意保存后用同一身份重连，移除全部电脑后清空', () async {
      await computers.appearance.useImage(Uint8List.fromList([1]));
      await computers.pair(host.link(), keep: true);
      final client = host.clients.last;
      computers.dispose();

      computers = await Computers.load(askToSave: true);
      expect(computers.vault.keeps, isTrue);
      expect(computers.appearance.image, [1]);
      final seen = host.clients.length;
      await until(() => host.clients.length > seen);
      expect(host.clients.last, client);

      await computers.remove(computers.all.single);
      expect(await stored(), isEmpty);
      expect(folder.listSync(), isEmpty);
      expect(computers.vault.keeps, isFalse);
    });
  });

  test('App 在后台时配对完成的电脑不做心跳，回到前台再开始', () async {
    var pings = 0;
    host.onMessage = (message, send) {
      if (message is Hello) {
        send(const Welcome(versions: protocolVersions, version: 4, features: PeerFeatures(heartbeat: true)));
      }
      if (message is Ping) pings++;
    };
    // 心跳是唯一的周期计时。
    var heartbeats = 0;
    final counting = ZoneSpecification(
      createPeriodicTimer: (_, parent, zone, period, run) {
        heartbeats++;
        return parent.createPeriodicTimer(zone, period, run);
      },
    );
    await runZoned(() async {
      final pairing = computers.pair(host.link());
      computers.pause();
      await pairing;
      final computer = computers.all.single;
      await until(() => computer.status == ConnectionStatus.open);
      expect(heartbeats, 0);
      computers.resume();
      expect(heartbeats, 1);
      await until(() => pings == 1);
    }, zoneSpecification: counting);
  });

  test('多个地址同时可用时，只有一条连接使用邀请', () async {
    final port = host.address.split(':').last;
    // 占用端口但不应答的地址不能拖住其他地址。
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(silent.close);
    final watch = Stopwatch()..start();
    await computers.pair(host.link(addresses: ['127.0.0.1:${silent.port}', host.address, 'localhost:$port']));
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    expect(host.pairings, 1);
    expect(computers.all, hasLength(1));
  });

  test('不再信任后重新配对，保留没发出的内容，用原来的请求 ID 核对', () async {
    final sent = <Request>[];
    var answer = false;
    host.onMessage = (message, send) {
      if (message is Hello) return send(welcome);
      if (message is! Request) return;
      if (message.command is SendTurn || message.command is AnswerQuestion) {
        sent.add(message);
        if (!answer) return;
      }
      send(
        Response(
          requestId: message.requestId,
          result: switch (message.command) {
            GetSnapshot() => snapshot(1, const []),
            Subscribe() => const Subscribed(streamId: 'a', highWater: 1),
            ListProjects() => const ListProjectsResult(projects: []),
            ListSessions() => const ListSessionsResult(sessions: []),
            SendTurn() => turn('t', ExecutionStatus.running),
            _ => const Ok(),
          },
        ),
      );
    };
    await computers.pair(host.link());
    final computer = computers.all.single;
    await until(() => computer.status == ConnectionStatus.open);
    final sending = computer.conversation('s')..open();
    await until(() => sending.timeline != null);
    final editing = computer.conversation('other')..draft.text = '还没写完';
    editing.replyTo('q').fields['name'] = '填了一半';
    editing.pick(batch('b'), 0, (_) => const BatchPick(choice: 1));
    sending.draft.text = '你好';
    unawaited(sending.send());
    unawaited(
      sending.respond(
        'q',
        const AnswerQuestion(
          sessionId: 's',
          questionId: 'q',
          answer: QuestionAnswer(selected: ['1'], text: ''),
        ),
      ),
    );
    await until(() => sent.length == 2);

    host.reject = ConnectionRejectReason.unknownClient;
    await host.sockets.last.close();
    await until(() => computer.status == ConnectionStatus.untrusted);
    host.reject = null;
    answer = true;
    final moved = 'localhost:${host.address.split(':').last}';
    await computers.pair(host.link(addresses: [moved]));

    expect(computers.all.single, same(computer));
    expect(computer.host.addresses, [moved]);
    await until(() => computer.status == ConnectionStatus.open && !sending.sending && sending.replyTo('q').done);
    expect(sent.map((request) => request.requestId).toSet(), hasLength(2));
    expect(sent, hasLength(4));
    expect(sending.draft.text, isEmpty);
    expect(editing.draft.text, '还没写完');
    expect(editing.replyTo('q').fields, {'name': '填了一半'});
    expect(editing.batch.value!.answered, 1);

    computers.dispose();
    computers = await Computers.load();
    expect(computers.all.single.host.addresses, [moved]);
  });

  test('连接正常时重新配对，换用新地址重连一次', () async {
    host.onMessage = (message, send) {
      if (message is Hello) send(welcome);
    };
    await computers.pair(host.link());
    final computer = computers.all.single;
    await until(() => computer.status == ConnectionStatus.open);
    await computers.pair(host.link());
    expect(computers.all.single, same(computer));
    expect(computer.status, ConnectionStatus.reconnecting);
    await until(() => computer.status == ConnectionStatus.open);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    // 两次配对，两次连接。
    expect(host.handshakes, 4);
  });

  test('各种失败分别说明原因，不保存电脑', () async {
    await expectLater(computers.pair('tenon://pair?v=1'), failsWith(PairingFailure.invalid));

    for (final (reason, failure) in [
      (ConnectionRejectReason.pairingExpired, PairingFailure.expired),
      (ConnectionRejectReason.pairingUsed, PairingFailure.used),
      (ConnectionRejectReason.unknownClient, PairingFailure.refused),
      (ConnectionRejectReason.version, PairingFailure.incompatible),
    ]) {
      host.reject = reason;
      await expectLater(computers.pair(host.link()), failsWith(failure));
    }
    host.reject = null;

    // 邀请被新的替换后，电脑认证失败会直接断开。
    await expectLater(computers.pair(host.link(secret: Uint8List(16))), failsWith(PairingFailure.revoked));

    final link = host.link();
    await host.close();
    await expectLater(computers.pair(link), failsWith(PairingFailure.unreachable));
    expect(computers.all, isEmpty);
  });

  group('relay', () {
    late FakeRelay relay;
    setUp(() async => relay = await FakeRelay.start());
    tearDown(() => relay.close());

    Future<Computer> connected(String link) async {
      await computers.pair(link);
      final computer = computers.all.single;
      await until(() => computer.status == ConnectionStatus.open);
      return computer;
    }

    void answerHello({PeerFeatures features = const PeerFeatures(hostRoutes: true), HostRoutes? routes}) =>
        host.onMessage = (message, send) {
          if (message case Request(:final requestId, :final command)) {
            return send(
              Response(
                requestId: requestId,
                result: command is ListProjects
                    ? const ListProjectsResult(projects: [])
                    : const ListSessionsResult(sessions: []),
              ),
            );
          }
          if (message is! Hello) return;
          send(Welcome(versions: protocolVersions, version: 4, features: features));
          if (routes != null) send(routes);
        };

    test('只有 relay 的邀请也能配对，保存后重新启动仍走 relay', () async {
      relay.upstream = host.address;
      answerHello();
      final computer = await connected(host.link(addresses: []) + relay.query);
      expect(computer.client.transport, Transport.relay);
      computers.dispose();

      computers = await Computers.load();
      expect(computers.all.single.host.relay!.toJson(), relay.route.toJson());
      await until(() => computers.all.single.status == ConnectionStatus.open);
    });

    test('两条路同时可用时，只有一条使用邀请', () async {
      relay.upstream = host.address;
      answerHello();
      await connected(host.link() + relay.query);
      expect(host.pairings, 1);
    });

    test('一条路用掉邀请后答复丢了，换另一条路仍算配对成功', () async {
      host.loseReply = true;
      relay.upstream = host.address;
      answerHello();
      final computer = await connected(host.link() + relay.query);
      expect(host.pairings, 2);
      expect(computer.host.name, '书房的 Mac');
    });

    test('答复丢了又没有别的路，再粘贴一次同一份邀请就能连上', () async {
      host.loseReply = true;
      answerHello();
      await expectLater(computers.pair(host.link()), failsWith(PairingFailure.revoked));
      await connected(host.link());
    });

    test('relay 的失败分别说明原因，直连能用时不受影响', () async {
      final link = host.link(addresses: []) + relay.query;
      for (final (code, failure) in [
        (4404, PairingFailure.offline),
        (4406, PairingFailure.relayUnsupported),
        (4430, PairingFailure.relayLimited),
      ]) {
        relay.closeCode = code;
        await expectLater(computers.pair(link), failsWith(failure));
      }
      await computers.pair(host.link() + relay.query);
      final unreachable = link;
      await relay.close();
      await expectLater(computers.pair(unreachable), failsWith(PairingFailure.relayUnreachable));
    });

    test('辅助路由只能从协商过能力的连接保存，撤回时清除且保留已有直连', () async {
      final assist = HostAssist(routeId: 'rt-${'a' * 52}');
      answerHello(
        features: const PeerFeatures(hostRoutes: true, directAssist: true, directChannel: true),
        routes: HostRoutes(addresses: const [], assist: assist),
      );
      final computer = await connected(host.link());
      await until(() => computer.host.assist != null);
      final saved = (await Vault().hosts()).single;
      expect(saved.assist?.routeId, assist.routeId);
      expect(saved.renamed('Mac').assist?.routeId, assist.routeId);
      expect(saved.relay, isNull);
      host.push(const HostRoutes(addresses: []));
      await until(() => computer.host.assist == null);
      expect((await Vault().hosts()).single.assist, isNull);
      expect(computer.client.address, host.address);
    });

    test('没有协商能力时不使用官方辅助路由', () async {
      final assist = HostAssist(routeId: 'rt-${'a' * 52}');
      answerHello(
        routes: HostRoutes(addresses: const ['10.0.0.1:1'], assist: assist),
      );
      final computer = await connected(host.link());
      await until(() => computer.host.addresses.length == 2);
      expect(computer.host.assist, isNull);
      expect(await computer.checkPath(CheckPath.assist), isFalse);
    });

    test('验证只走电脑标记的 Tailscale 地址，保存标记且不接替业务连接', () async {
      answerHello(
        routes: HostRoutes(addresses: [host.address], tailscaleAddress: host.address),
      );
      final computer = await connected(host.link());
      await until(() => computer.viaTailscale);
      expect((await Vault().hosts()).single.tailscaleAddress, host.address);
      final active = host.sockets.last;
      final before = host.handshakes;
      expect(await computer.checkPath(CheckPath.tailscale), isTrue);
      expect(host.handshakes, before + 1);
      expect(host.pairings, 1);
      expect(active.readyState, WebSocket.open);
      expect(computer.client.address, host.address);
    });

    test('Tailscale 端口接到另一台电脑时，即使原直连可用也验证失败', () async {
      final other = await FakeHost.start();
      addTearDown(other.close);
      answerHello(
        routes: HostRoutes(addresses: [host.address, other.address], tailscaleAddress: other.address),
      );
      final computer = await connected(host.link());
      await until(() => computer.host.tailscaleAddress != null);
      expect(computer.viaTailscale, isFalse);
      expect(await computer.checkPath(CheckPath.tailscale), isFalse);
      expect(other.handshakes, 1);
      expect(computer.status, ConnectionStatus.open);
      expect(computer.client.address, host.address);
      expect((await Vault().hosts()).single.id, computer.host.id);
      host.push(HostRoutes(addresses: [host.address], tailscaleAddress: other.address));
      await until(() => computer.host.tailscaleAddress == null);
      expect(await computer.checkPath(CheckPath.tailscale), isFalse);
      expect(other.handshakes, 1);
    });

    test('验证自建中继不使用普通直连，不更改保存的配对', () async {
      answerHello(
        routes: HostRoutes(addresses: [host.address], relay: relay.route),
      );
      final computer = await connected(host.link());
      await until(() => computer.host.relay != null);
      relay.upstream = host.address;
      expect(await computer.checkPath(CheckPath.relay), isTrue);
      relay.upstream = null;
      expect(await computer.checkPath(CheckPath.relay), isFalse);
      expect(computer.client.address, host.address);
      expect(host.pairings, 1);
      expect(computer.status, ConnectionStatus.open);
    });

    test('收到电脑的地址后整体替换并立即保存，保留正在用的直连地址', () async {
      answerHello(
        routes: HostRoutes(addresses: const ['10.0.0.9:1'], relay: relay.route),
      );
      final computer = await connected(host.link());
      await until(() => computer.host.relay != null);
      expect(computer.host.addresses, ['10.0.0.9:1', host.address]);
      expect((await Vault().hosts()).single.toJson(), computer.host.toJson());

      host.push(const HostRoutes(addresses: []));
      host.push(const HostRoutes(addresses: ['10.0.0.8:1']));
      await until(() => computer.host.relay == null);
      expect(computer.host.addresses, ['10.0.0.8:1', host.address]);
      expect((await Vault().hosts()).single.relay, isNull);
    });

    test('经中继连上后收到新的直连地址，立即试并切过去', () async {
      relay.upstream = host.address;
      answerHello(
        routes: HostRoutes(addresses: [host.address], relay: relay.route),
      );
      final computer = await connected(host.link(addresses: []) + relay.query);
      await until(() => computer.client.transport == Transport.direct);
      expect(computer.status, ConnectionStatus.open);
      await until(() => relay.sockets.last.readyState != WebSocket.open);
    });

    test('relay 的公网地址随 relay 保存和替换，只有它变化时不重拨，下次协商 WebRTC 用新的', () async {
      const channel = MethodChannel('FlutterWebRTC.Method');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Object? iceServers;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'createPeerConnection') return null;
        iceServers = ((call.arguments as Map)['configuration'] as Map)['iceServers'];
        throw PlatformException(code: '测试到此为止');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      HostRoutes routes(String? stunAddress) => HostRoutes(
        addresses: const [],
        relay: HostRelay(url: relay.route.url, routeId: relay.route.routeId, stunAddress: stunAddress),
      );
      relay.upstream = host.address;
      answerHello(features: const PeerFeatures(hostRoutes: true, directChannel: true), routes: routes('203.0.113.1'));
      final computer = await connected(host.link(addresses: []) + relay.query);
      await until(() => computer.host.relay!.stunAddress == '203.0.113.1');
      expect((await Vault().hosts()).single.relay!.stunAddress, '203.0.113.1');

      expect(iceServers, [
        {'urls': 'stun:127.0.0.1:3478'},
      ]);
      iceServers = null;
      final clients = relay.clients;
      host.push(routes('203.0.113.2'));
      await until(() => computer.host.relay!.stunAddress == '203.0.113.2');
      expect(iceServers, isNull);
      computer.client.retryNow();
      await until(() => iceServers != null);
      expect(iceServers, [
        {'urls': 'stun:127.0.0.1:3478'},
        {'urls': 'stun:203.0.113.2:3478'},
      ]);
      host.push(routes(null));
      await until(() => computer.host.relay!.stunAddress == null);
      expect((await Vault().hosts()).single.relay!.stunAddress, isNull);
      expect((relay.clients, computer.client.transport), (clients, Transport.relay));
    });

    test('旧的保存内容没有 relay 也能读', () {
      final saved = {
        'deviceId': 'host',
        'name': 'Mac',
        'publicKey': 'AAAA',
        'addresses': ['a:1'],
      };
      final old = PairedHost.fromJson(saved);
      expect(old.relay, isNull);
      expect(old.toJson(), saved);
    });
  });

  test('电脑撤销配对后停止重连', () async {
    await computers.pair(host.link());
    final computer = computers.all.single;
    await until(() => host.clients.length == 2);
    host.reject = ConnectionRejectReason.unknownClient;
    await host.sockets.last.close();
    await until(() => computer.status == ConnectionStatus.untrusted);
    final handshakes = host.handshakes;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(host.handshakes, handshakes);
  });
}
