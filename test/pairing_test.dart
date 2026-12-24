import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/batch_draft.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_host.dart';
import 'fake_link.dart';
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
