import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/dial.dart';
import 'package:tenon_mobile/connection/direct_assist.dart';
import 'package:tenon_mobile/connection/identity.dart';
import 'package:tenon_mobile/connection/socket_web.dart' as browser;
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'fake_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final identity = Identity(generateSecretKey());
  final route = 'rt-${'a' * 52}';
  late FakeHost host;
  late String endpoint;
  late PairingLink paired;
  final stopped = Completer<void>();
  ClientHandshake reconnect() => identity.reconnect(paired.deviceId, paired.publicKey);
  setUp(() async {
    host = await FakeHost.start(
      protocolSelector: (request, offered) {
        if (request.uri.path == '/signal') {
          expect(offered, ['tenon-relay.v1', route]);
          return 'tenon-relay.v1';
        }
        expect(request.uri.path, '/assist/client');
        expect(offered, ['tenon-assist.v1', route]);
        return 'tenon-assist.v1';
      },
    );
    endpoint = 'ws://${host.address}';
    paired = PairingLink.parse(host.link());
  });
  tearDown(() => host.close());

  test('辅助信令只用已配对身份交换一次加密的 offer 和 answer，随后关闭', () async {
    final messages = <Message>[];
    host.onMessage = (message, send) {
      messages.add(message);
      if (message case Request(:final requestId, command: OpenDirectChannel(offer: 'offer'))) {
        send(
          Response(
            requestId: requestId,
            result: const DirectChannelAnswer(answer: 'answer'),
          ),
        );
      }
    };
    expect(await exchangeAssist(reconnect, route, 'offer', stopped.future, endpoint: endpoint), 'answer');
    expect(host.pairings, 0);
    expect(host.handshakes, 1);
    expect(messages.single, isA<Request>());
    await until(() => host.sockets.single.readyState == WebSocket.closed);
  });

  test('跨网首次配对在信令上使用邀请，协商失败后用同一身份继续，邀请只使用一次', () async {
    HostHello? verified;
    host.onMessage = (message, send) {
      expect(message, isA<Request>());
      expect((message as Request).command, isA<OpenDirectChannel>());
      send(const Pong());
    };
    await expectLater(
      exchangeAssist(
        () => ClientHandshake.pair(paired, hello: identity.hello, secretKey: identity.secretKey),
        route,
        'offer',
        stopped.future,
        endpoint: endpoint,
        service: true,
        paired: (hello) => verified = hello,
      ),
      throwsA(DialFailure.handshake),
    );
    expect(verified?.deviceId, paired.deviceId);
    final (_, socket) = await dial([host.address], reconnect);
    socket.close();
    expect(host.pairings, 1);
    expect(host.clients, [identity.hello.clientId, identity.hello.clientId]);
  });

  test('浏览器遇到旧版中继缺少信令入口时仍可尝试业务通道，业务通道失败才退避', () {
    final error = WebSocketChannelException('WebSocket connection failed');
    expect(browser.isRateLimited(error, signal: true), isFalse);
    expect(browser.isRateLimited(error), isTrue);
  });

  test('拒绝不匹配的回复和非协商消息', () async {
    for (final message in [
      const Response(
        requestId: 'other',
        result: DirectChannelAnswer(answer: 'wrong'),
      ),
      const Pong(),
    ]) {
      host.onMessage = (_, send) => send(message);
      await expectLater(
        exchangeAssist(reconnect, route, 'offer', stopped.future, endpoint: endpoint),
        throwsA(DialFailure.handshake),
      );
    }
  });

  test('电脑身份不匹配时不发送候选地址', () async {
    final other = publicKeyOf(generateSecretKey());
    host.onMessage = (_, _) => fail('未验证身份不能发送 offer');
    await expectLater(
      exchangeAssist(() => identity.reconnect('host', other), route, 'offer', stopped.future, endpoint: endpoint),
      throwsA(isA<Exception>()),
    );
  });

  test('已在同网连上就取消等待，不创建 WebRTC 或信令连接', () async {
    await expectLater(
      dialAssisted(reconnect, HostAssist(routeId: route), Future.value(), waitForDirect: true),
      throwsA(DialFailure.unreachable),
    );
    expect(host.handshakes, 0);
  });
}
