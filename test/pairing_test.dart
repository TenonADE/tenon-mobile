import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_host.dart';

void main() {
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

  test('同一台电脑重新配对时替换旧记录', () async {
    await computers.pair(host.link());
    await computers.pair(host.link());
    expect(computers.all, hasLength(1));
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
