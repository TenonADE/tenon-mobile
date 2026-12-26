import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:tenon_mobile/connection/connection.dart';
import 'package:tenon_mobile/connection/dial.dart';
import 'package:tenon_mobile/connection/identity.dart';
import 'package:tenon_mobile/connection/webrtc.dart';
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_host.dart';
import 'fake_link.dart';
import 'fake_peer.dart';

void main() {
  final identity = Identity(generateSecretKey());

  Future<Link> dialPeer(
    FakePeer peer, {
    Uint8List? publicKey,
    HostRelay relay = const HostRelay(url: 'wss://relay.example.com:8443', routeId: 'rt'),
    Future<String> Function(String offer)? exchange,
    Future<void>? cancelled,
  }) => dialWebRtc(
    () => identity.reconnect('host', publicKey ?? publicKeyOf(generateSecretKey())),
    stunUrl: relay.url,
    stunAddress: relay.stunAddress,
    exchange: exchange ?? (_) async => 'answer',
    cancelled: cancelled ?? Completer<void>().future,
    create: peer.create,
  );

  test('切网后自动重连和手动验证依次协商，测试连接独立关闭', () async {
    final queue = DirectNegotiations();
    final stop = Completer<void>();
    final business = FakeLink();
    final probe = FakeLink();
    final connecting = Completer<Link>();
    final busy = queue.run(stop.future, () => connecting.future);
    var started = false;
    final check = queue.run(stop.future, () async {
      started = true;
      return probe;
    });
    await Future<void>.delayed(Duration.zero);
    expect(started, isFalse);
    connecting.complete(business);
    expect(await busy, same(business));
    (await check).close();
    expect(probe.closed, isTrue);
    expect(business.closed, isFalse);
    business.close();
  });

  test('上一份协商失败后跳过已取消的检查，后续仍可重连', () async {
    final queue = DirectNegotiations();
    final stop = Completer<void>();
    final connecting = Completer<Link>();
    final first = queue.run(stop.future, () => connecting.future);
    final cancelled = Completer<void>();
    final check = queue.run(cancelled.future, () => fail('检查已取消'));
    cancelled.complete();
    final result = Future.wait([
      expectLater(first, throwsA(DialFailure.handshake)),
      expectLater(check, throwsA(DialFailure.unreachable)),
    ]);
    await Future<void>.delayed(Duration.zero);
    connecting.completeError(DialFailure.handshake);
    await result;
    final link = await queue.run(stop.future, () async => FakeLink());
    link.close();
  });

  group('协商', () {
    /// 开始协商，返回结束时的错误。
    Object? Function() start(
      FakePeer peer, {
      Future<String> Function(String offer)? exchange,
      Future<void>? cancelled,
    }) {
      Object? error;
      dialPeer(
        peer,
        exchange: exchange,
        cancelled: cancelled,
      ).then<void>((_) => fail('不该连上'), onError: (Object value) => error = value);
      return () => error;
    }

    test('只要 DataChannel，STUN 用 relay 的主机名和公网地址，相同时只传一个，发出收集好的 offer', () {
      fakeAsync((clock) {
        for (final (url, stunAddress, stun) in [
          ('wss://relay.example.com:8443', null, ['stun:relay.example.com:3478']),
          ('wss://relay.example.com:8443', '203.0.113.1', ['stun:relay.example.com:3478', 'stun:203.0.113.1:3478']),
          ('wss://203.0.113.1', '203.0.113.1', ['stun:203.0.113.1:3478']),
          ('ws://[::1]:8787', null, ['stun:[::1]:3478']),
        ]) {
          final peer = FakePeer();
          final offers = <String>[];
          dialPeer(
            peer,
            relay: HostRelay(url: url, routeId: 'rt', stunAddress: stunAddress),
            exchange: (offer) async {
              offers.add(offer);
              return 'answer';
            },
          ).ignore();
          clock.flushMicrotasks();
          expect(peer.configuration, {
            'iceServers': [
              for (final url in stun) {'urls': url},
            ],
          });
          expect(peer.offerConstraints, isEmpty);
          expect((peer.channel.init.ordered, peer.channel.init.maxRetransmits), (true, -1));
          expect((offers.single, peer.answer), ('收集好的 offer', 'answer'));
          clock.elapse(const Duration(seconds: 30));
        }
      });
    });

    test('收集地址最多等 3 秒，30 秒没打开就放弃并释放', () {
      fakeAsync((clock) {
        final peer = FakePeer(gathers: false);
        var sent = false;
        final error = start(
          peer,
          exchange: (_) async {
            sent = true;
            return 'answer';
          },
        );
        clock.elapse(const Duration(milliseconds: 2999));
        expect(sent, isFalse);
        clock.elapse(const Duration(milliseconds: 1));
        expect(sent, isTrue);
        clock.elapse(const Duration(milliseconds: 26999));
        expect((error(), peer.disposed), (null, false));
        clock.elapse(const Duration(milliseconds: 1));
        expect((error(), peer.disposed), (DialFailure.unreachable, true));
        expect(clock.pendingTimers, isEmpty);
      });
    });

    test('每一步都能取消并释放', () {
      fakeAsync((clock) {
        final gathering = FakePeer(gathers: false);
        final exchanging = FakePeer();
        final opening = FakePeer();
        for (final (peer, exchange) in [
          (gathering, null),
          (exchanging, (String _) => Completer<String>().future),
          (opening, null),
        ]) {
          final cancelled = Completer<void>();
          final error = start(peer, exchange: exchange, cancelled: cancelled.future);
          clock.elapse(const Duration(seconds: 1));
          expect(peer.disposed, isFalse);
          cancelled.complete();
          clock.flushMicrotasks();
          expect((error(), peer.disposed), (DialFailure.unreachable, true));
        }
        expect(clock.pendingTimers, isEmpty);
      });
    });

    test('还没建好就取消，建好后立即释放', () {
      fakeAsync((clock) {
        final peer = FakePeer();
        final created = Completer<RTCPeerConnection>();
        dialWebRtc(
          () => fail('不该握手'),
          stunUrl: 'wss://r',
          exchange: (_) async => fail('不该发出 offer'),
          cancelled: Future.value(),
          create: (_) => created.future,
        ).ignore();
        clock.flushMicrotasks();
        created.complete(peer);
        clock.flushMicrotasks();
        expect(peer.disposed, isTrue);
        expect(clock.pendingTimers, isEmpty);
      });
    });

    test('区分不支持和暂时失败，都释放', () {
      fakeAsync((clock) {
        for (final (code, unsupported) in [
          ('PeerUnsupported', true),
          ('DirectChannelUnavailable', true),
          ('DirectChannelClosed', false),
          ('InvalidDirectOffer', false),
        ]) {
          final peer = FakePeer();
          final error = start(
            peer,
            exchange: (_) async => throw RequestFailed(CommandError(code: code, message: '收集好的 offer')),
          );
          clock.flushMicrotasks();
          expect(error(), unsupported ? isA<WebRtcUnsupported>() : DialFailure.unreachable);
          expect(peer.disposed, isTrue);
        }
        Object? error;
        dialWebRtc(
          () => fail('不该握手'),
          stunUrl: 'wss://r',
          exchange: (_) async => '',
          cancelled: Completer<void>().future,
          // 原生库的报错不是 Exception。
          create: (_) => throw '加载不了',
        ).then<void>((_) {}, onError: (Object value) => error = value);
        clock.flushMicrotasks();
        expect(error, isA<WebRtcUnsupported>());
      });
    });
  });

  group('打开后', () {
    late FakeHost host;
    late FakePeer peer;
    late Link link;
    late List<Object?> received;
    late bool done;

    setUp(() async {
      host = await FakeHost.start();
      peer = FakePeer(upstream: host.address);
      link = await dialPeer(peer, publicKey: PairingLink.parse(host.link()).publicKey);
      received = [];
      done = false;
      link.messages.listen(received.add, onDone: () => done = true, onError: (_) {});
    });
    tearDown(() async {
      link.close();
      await host.close();
    });

    test('重新握手后收发，接近 1 MiB 的消息分片发送，缓冲不超过上限', () async {
      final messages = <Message>[];
      host.onMessage = (message, send) {
        messages.add(message);
        if (messages.length == 2) send(const Pong());
      };
      final text = 'a' * (1024 * 1024 - 200);
      link
        ..send(
          Request(
            requestId: '1',
            command: SendTurn(sessionId: 's', text: text),
          ),
        )
        ..send(const Ping());
      await until(() => received.isNotEmpty);
      expect(host.clients, [identity.hello.clientId]);
      expect((((messages.first as Request).command) as SendTurn).text, text);
      expect(messages.last, isA<Ping>());
      expect(peer.channel.fragments.length, greaterThan(64));
      expect(peer.channel.fragments.every((length) => length <= maxFragmentBytes), isTrue);
      expect(peer.channel.maxBuffered, lessThanOrEqualTo(FakeChannel.capacity));
      expect(received, [const Pong().toJson()]);
    });

    test('缓冲一直不降就停在上限，关闭后不再发', () async {
      peer.channel.drain = 0;
      link.send(
        Request(
          requestId: '1',
          command: SendTurn(sessionId: 's', text: 'a' * 900000),
        ),
      );
      await until(() => peer.channel.buffered >= 256 * 1024);
      final sent = peer.channel.fragments.length;
      link.close();
      peer.channel.buffered = 0;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect((peer.channel.fragments.length, peer.disposed), (sent, true));
    });

    test('收到不合规的分片或文本就关闭', () async {
      peer.channel.receive(Uint8List.fromList([0, 1, 2]));
      await until(() => done);
      expect(peer.disposed, isTrue);
      expect(received, isEmpty);

      final other = FakePeer(upstream: host.address);
      await dialPeer(other, publicKey: PairingLink.parse(host.link()).publicKey);
      other.channel.onMessage!(RTCDataChannelMessage('文本'));
      expect(other.disposed, isTrue);
    });

    test('通道关闭或连接失败时立即结束并释放', () async {
      peer.channel.closeRemotely();
      await until(() => done);
      expect(peer.disposed, isTrue);

      final other = FakePeer(upstream: host.address);
      await dialPeer(other, publicKey: PairingLink.parse(host.link()).publicKey);
      other.onConnectionState!(.RTCPeerConnectionStateDisconnected);
      expect(other.disposed, isFalse);
      other.onConnectionState!(.RTCPeerConnectionStateFailed);
      expect(other.disposed, isTrue);
    });

    test('公钥不对时握手失败并释放', () async {
      final other = FakePeer(upstream: host.address);
      await expectLater(dialPeer(other), throwsA(DialFailure.unreachable));
      expect(other.disposed, isTrue);
    });
  });
}
