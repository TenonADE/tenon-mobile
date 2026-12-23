import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/dial.dart';
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_host.dart';
import 'fake_link.dart';

/// 接受 TCP 但从不回应 WebSocket 升级的电脑。
class _SilentHost {
  _SilentHost._(this._server) {
    _server.listen((socket) {
      accepted++;
      socket.listen((_) {}, onError: (_) {}, onDone: () => closed++, cancelOnError: false);
    });
  }

  static Future<_SilentHost> start() async => _SilentHost._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0));

  final ServerSocket _server;
  int accepted = 0;
  int closed = 0;

  String get address => '127.0.0.1:${_server.port}';

  Future<void> close() => _server.close();
}

void main() {
  late _SilentHost silent;
  final secretKey = generateSecretKey();
  const hello = ClientHello(clientId: 'mobile', name: '手机', versions: protocolVersions);

  setUp(() async => silent = await _SilentHost.start());
  tearDown(() => silent.close());

  ClientHandshake handshake() => ClientHandshake.reconnect(
    deviceId: 'host',
    publicKey: publicKeyOf(secretKey),
    hello: hello,
    secretKey: secretKey,
  );

  test('超时后立即关闭没连上的连接', () async {
    await expectLater(dial([silent.address], handshake), throwsA(DialFailure.unreachable));
    expect(silent.accepted, 1);
    await until(() => silent.closed == 1);
  });

  test('选中其他地址后立即关闭没连上的连接', () async {
    final host = await FakeHost.start();
    addTearDown(host.close);
    final link = PairingLink.parse(host.link());
    final (_, connection) = await dial([
      silent.address,
      host.address,
    ], () => ClientHandshake.pair(link, hello: hello, secretKey: secretKey));
    addTearDown(connection.close);
    await until(() => silent.accepted == 1 && silent.closed == 1);
    // 只释放没选中的，选中的仍可用。
    host.onMessage = (message, send) => send(welcome);
    connection.send(const Hello(versions: protocolVersions));
    expect(await connection.messages.first, isNotNull);
  });

  test('连得上但握手失败的连接立即释放，不等其他地址', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var released = false;
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) => socket.add([1, 2, 3]), onDone: () => released = true);
    });
    var finished = false;
    final dialing = expectLater(
      dial([silent.address, '127.0.0.1:${server.port}'], handshake).whenComplete(() => finished = true),
      throwsA(DialFailure.handshake),
    );
    await until(() => released);
    expect(finished, isFalse);
    await dialing;
  });

  test('停掉 WebSocket 自带的 ping 后连接仍可用', () async {
    final host = await FakeHost.start();
    addTearDown(host.close);
    final link = PairingLink.parse(host.link());
    final (_, connection) = await dial([
      host.address,
    ], () => ClientHandshake.pair(link, hello: hello, secretKey: secretKey));
    addTearDown(connection.close);
    connection.stopPing();
    host.onMessage = (message, send) => send(const Pong());
    connection.send(const Ping());
    expect(await connection.messages.first, {'type': 'Pong'});
  });

  test('关闭客户端时立即关闭没连上的连接，不再重试', () async {
    final statuses = <ConnectionStatus>[];
    final client = DaemonClient(
      dial: (cancelled) async => (await dial([silent.address], handshake, cancelled: cancelled)).$2,
      onStatus: (status, _) => statuses.add(status),
      onListChanged: (_) {},
      onActivities: (_) {},
      retryDelays: const [Duration.zero],
    )..start();
    await until(() => silent.accepted == 1);
    client.close();
    final watch = Stopwatch()..start();
    await until(() => silent.closed == 1);
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(silent.accepted, 1);
    expect(statuses, [ConnectionStatus.connecting]);
  });
}
