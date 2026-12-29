import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/dial.dart';
import 'package:tenon_mobile/connection/webrtc.dart';
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'daemon_client_test.dart' show turnStarted;
import 'fake_link.dart';

/// 一次拨号，结果由测试给出。
class _Call {
  _Call(this.cancelled) {
    unawaited(cancelled.then((_) => abandoned = true));
  }

  final Future<void> cancelled;
  final _result = Completer<Link>();
  bool abandoned = false;

  /// 完成加密握手，还没协商。
  FakeLink connect([String? address]) {
    final link = FakeLink(address: address);
    _result.complete(link);
    return link;
  }

  void fail(Exception error) => _result.completeError(error);
}

void main() {
  const direct = Transport.direct;
  const relay = Transport.relay;
  const webRtc = Transport.webrtc;
  const assist = Transport.assist;
  late Map<Transport, List<_Call>> calls;
  late List<ConnectionStatus> statuses;
  late List<HostRoutes> routes;
  late List<Object?> activities;
  late DaemonClient client;
  late FakeAsync clock;

  void flush() => clock.flushMicrotasks();

  /// 协商成功。
  FakeLink open(Transport transport, {Welcome host = welcome}) {
    final link = calls[transport]!.last.connect(transport == direct ? '10.0.0.1:1' : null);
    flush();
    link.receive(host);
    flush();
    return link;
  }

  void fail(Transport transport, Exception error) {
    calls[transport]!.last.fail(error);
    flush();
  }

  /// 用假时钟。旧主机仅在中继建立后允许通过业务 RPC 协商升级。
  void run(void Function() body, {bool hasRelay = true, bool hasAssist = false, bool hasSignal = false}) =>
      fakeAsync((fake) {
        clock = fake;
        calls = {for (final path in Transport.values) path: []};
        statuses = [];
        routes = [];
        activities = [];
        client = DaemonClient(
          dial: (transport, cancelled) {
            if (transport == relay && !hasRelay || transport == assist && !hasAssist) return null;
            if (transport == webRtc &&
                !hasSignal &&
                (client.transport != relay || !client.supports((f) => f.directChannel))) {
              return null;
            }
            final call = _Call(cancelled);
            calls[transport]!.add(call);
            return call._result.future;
          },
          onStatus: (status, _) => statuses.add(status),
          onListChanged: (_) {},
          onActivities: (list) => activities.add(list.single.waitingCount),
          onRoutes: routes.add,
        )..start();
        flush();
        body();
        client.close();
        flush();
        expect(fake.pendingTimers, isEmpty);
      });

  // 给已有的旧版中继用例模拟直连不通，随后继续尝试恢复。
  FakeLink fallback({Welcome host = welcome, bool retry = false}) {
    if (!calls[direct]!.last._result.isCompleted) fail(direct, DialFailure.unreachable);
    final result = open(relay, host: host);
    if (retry) client.retryNow();
    return result;
  }

  int count(Transport transport) => calls[transport]!.length;

  const beating = Welcome(
    versions: protocolVersions,
    version: 4,
    features: PeerFeatures(directChannel: true, heartbeat: true),
  );
  int pings(FakeLink link) => link.sent.whereType<Ping>().length;

  group('拨号', () {
    test('回前台后才收到断开通知，直连和中继只立即拨一次', () {
      run(() {
        final first = open(direct, host: beating);
        client
          ..pause()
          ..resume();
        first.drop();
        flush();
        expect((count(direct), count(relay)), (2, 2));
        open(direct, host: beating).drop();
        flush();
        expect((count(direct), count(relay)), (2, 2));
        clock.elapse(const Duration(milliseconds: 250));
        expect((count(direct), count(relay)), (3, 2));
        clock.elapse(const Duration(milliseconds: 750));
        expect(count(relay), 3);
      });
    });

    test('已知地址先协商好就放弃中继，不打洞也不重拨中继', () {
      run(() {
        expect((count(direct), count(webRtc), count(relay)), (1, 0, 1));
        final pending = calls[relay]!.single.connect();
        flush();
        open(direct);
        expect(pending.closed, isTrue);
        clock.elapse(const Duration(hours: 1));
        expect((client.transport, client.address), (direct, '10.0.0.1:1'));
        expect((count(webRtc), count(relay)), (0, 1));
      }, hasSignal: true);
    });

    test('已知地址不通、打洞还没结果时立即用中继，打通后无缝切过去', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        final rtc = calls[webRtc]!.single;
        final link = open(
          relay,
          host: const Welcome(
            versions: protocolVersions,
            version: 4,
            features: PeerFeatures(directChannel: true, relayService: true),
          ),
        );
        expect((client.transport, clock.elapsed), (relay, Duration.zero));
        clock.elapse(const Duration(seconds: 20));
        expect((count(webRtc), rtc.abandoned), (1, false));
        open(webRtc);
        expect((client.transport, link.closed), (webRtc, true));
        expect(statuses, [ConnectionStatus.connecting, ConnectionStatus.open, ConnectionStatus.open]);
      }, hasSignal: true);
    });

    test('打洞先协商好才放弃中继，打洞失败也不重复拨中继', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        final rtc = calls[webRtc]!.single.connect();
        flush();
        expect(calls[relay]!.single.abandoned, isFalse);
        rtc.receive(welcome);
        flush();
        expect((client.transport, calls[relay]!.single.abandoned), (webRtc, true));
        clock.elapse(const Duration(minutes: 1));
        expect(count(relay), 1);
      }, hasSignal: true);
      run(() {
        fail(direct, DialFailure.unreachable);
        fail(webRtc, DialFailure.handshake);
        expect(count(relay), 1);
        open(relay, host: beating);
        clock.elapse(const Duration(seconds: 2));
        expect((client.transport, count(webRtc)), (relay, 2));
      }, hasSignal: true);
    });

    test('中继不通、被限流或版本不支持都不影响打洞，连上后清除失败原因', () {
      for (final error in [DialFailure.relayUnreachable, DialFailure.relayLimited, DialFailure.relayUnsupported]) {
        run(() {
          fail(relay, error);
          fail(direct, DialFailure.unreachable);
          expect(client.failure, error);
          open(webRtc);
          clock.elapse(const Duration(minutes: 2));
          expect((client.transport, client.failure, count(relay)), (webRtc, null, 1));
        }, hasSignal: true);
      }
    });

    test('信令限流只暂停打洞，换地址和前后台切换都等满一分钟，中继照常使用', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        fail(webRtc, DialFailure.relayLimited);
        expect(client.failure, DialFailure.relayLimited);
        client.retryNow();
        open(relay);
        expect(client.failure, isNull);
        client.addressesChanged();
        client
          ..pause()
          ..resume();
        clock.elapse(const Duration(seconds: 59));
        expect((count(webRtc), count(relay)), (1, 1));
        clock.elapse(const Duration(seconds: 1));
        expect(count(webRtc), 2);
      }, hasSignal: true);
    });

    test('中继和信令都被限流时仍能走旧版辅助直连', () {
      run(
        () {
          fail(relay, DialFailure.relayLimited);
          fail(direct, DialFailure.unreachable);
          fail(webRtc, DialFailure.relayLimited);
          open(assist);
          expect(client.transport, assist);
        },
        hasSignal: true,
        hasAssist: true,
      );
    });

    test('未连上时反复切回前台，每次立即重拨中继，旧尝试不能覆盖新连接', () {
      run(() {
        for (var i = 1; i <= 3; i++) {
          fail(direct, DialFailure.unreachable);
          final previous = calls[relay]!.last;
          client
            ..pause()
            ..resume();
          flush();
          expect((count(relay), previous.abandoned), (i + 1, true));
        }
        open(relay);
        calls[relay]!.first.fail(const ConnectionRejected(ConnectionRejectReason.unknownClient));
        flush();
        expect((client.transport, statuses.last), (relay, ConnectionStatus.open));
      }, hasSignal: true);
    });

    test('中继先连上时保留正在进行的辅助直连，成功后切换', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        final link = open(relay);
        expect(calls[assist]!.single.abandoned, isFalse);
        open(assist);
        expect((client.transport, link.closed), (assist, true));
      }, hasAssist: true);
    });

    test('辅助直连断开后重连，局域网恢复后接替', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        final live = open(assist);
        expect(client.transport, assist);
        live.drop();
        flush();
        fail(direct, DialFailure.unreachable);
        expect(count(assist), 2);
        open(assist);
        client.retryNow();
        open(direct);
        expect((client.transport, count(relay)), (direct, 2));
      }, hasAssist: true);
    });

    test('旧辅助信令失败不改变配对状态，可回到中继并重试直连', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        fail(assist, const ConnectionRejected(ConnectionRejectReason.unknownClient));
        expect(statuses, isNot(contains(ConnectionStatus.untrusted)));
        open(relay);
        client.retryNow();
        open(direct);
        expect(client.transport, direct);
      }, hasAssist: true);
    });

    test('直连握手后卡在协商时先用中继，超时后关闭直连', () {
      run(() {
        final stuck = calls[direct]!.single.connect();
        flush();
        open(relay);
        expect((client.transport, stuck.closed), (relay, false));
        clock.elapse(const Duration(seconds: 10));
        expect(stuck.closed, isTrue);
        expect(client.transport, relay);
      });
    });

    test('各按自己的间隔重试，互不等待', () {
      run(() {
        for (var second = 0; second < 20; second++) {
          for (final transport in [direct, relay]) {
            if (!calls[transport]!.last._result.isCompleted) fail(transport, DialFailure.unreachable);
          }
          clock.elapse(const Duration(seconds: 1));
        }
        expect(count(direct), inInclusiveRange(6, 8));
        expect(count(relay), inInclusiveRange(4, 5));
      });
    });

    test('以 relay 的原因为准，没有 relay 时用直连的', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        expect(client.failure, isNull);
        fail(relay, DialFailure.offline);
        expect(client.failure, DialFailure.offline);
      });
      run(() {
        fail(relay, DialFailure.offline);
        fail(direct, DialFailure.unreachable);
        fail(webRtc, DialFailure.relayLimited);
        expect(client.failure, DialFailure.offline);
      }, hasSignal: true);
      run(hasRelay: false, () {
        fail(direct, DialFailure.unreachable);
        expect(client.failure, DialFailure.unreachable);
      });
    });

    test('被 relay 限流时隔 1 分钟再试，回到前台也不提前，直连照常', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        fail(relay, DialFailure.relayLimited);
        client.retryNow();
        expect((count(direct), count(relay)), (2, 1));
        clock.elapse(const Duration(seconds: 59));
        expect(count(relay), 1);
        clock.elapse(const Duration(seconds: 1));
        expect(count(relay), 2);
      });
    });

    test('relay 不支持这个版本时不再试它，直连照常', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        fail(relay, DialFailure.relayUnsupported);
        client.retryNow();
        clock.elapse(const Duration(hours: 1));
        expect((count(direct), count(relay)), (2, 1));
        client
          ..pause()
          ..resume();
        expect((count(direct), count(relay)), (3, 1));
        expect(client.failure, DialFailure.relayUnsupported);
        client.reconnect();
        fail(direct, DialFailure.unreachable);
        expect(count(relay), 2);
      });
    });

    test('电脑明确拒绝时两条路都停下', () {
      run(() {
        fail(direct, const ConnectionRejected(ConnectionRejectReason.unknownClient));
        expect(statuses.last, ConnectionStatus.untrusted);
        expect(calls[relay]!.single.abandoned, isTrue);
        clock.elapse(const Duration(hours: 1));
        expect((count(direct), count(relay)), (1, 1));
      });
    });

    test('断开后直连等 250 毫秒，中继独立等 1 秒', () {
      run(() {
        open(direct).drop();
        flush();
        expect(statuses.last, ConnectionStatus.reconnecting);
        clock.elapse(const Duration(milliseconds: 250));
        expect((count(direct), count(relay)), (2, 1));
        clock.elapse(const Duration(milliseconds: 750));
        expect((count(direct), count(relay)), (2, 2));
      });
    });
  });

  test('中继被限流后直连短暂连上又断开，不提前重拨中继', () {
    run(() {
      fail(relay, DialFailure.relayLimited);
      open(direct).drop();
      clock.elapse(const Duration(seconds: 59));
      expect(count(relay), 1);
      clock.elapse(const Duration(seconds: 1));
      expect(count(relay), 2);
    });
  });

  group('用上中继后', () {
    test('正在拨的直连继续，失败后按较长的间隔重试', () {
      run(() {
        fallback(retry: true);
        expect(calls[direct]!.last.abandoned, isFalse);
        fail(direct, DialFailure.unreachable);
        for (final (wait, dials) in [(30, 2), (60, 3), (120, 4), (300, 5), (300, 6)]) {
          clock.elapse(Duration(seconds: wait - 1));
          expect(count(direct), dials);
          clock.elapse(const Duration(seconds: 1));
          expect(count(direct), dials + 1);
          fail(direct, DialFailure.unreachable);
        }
        expect(statuses, [ConnectionStatus.connecting, ConnectionStatus.open]);
      });
    });

    test('回到前台或收到新地址时立即试直连，正在拨旧地址的放弃', () {
      run(() {
        final link = fallback(retry: true);
        fail(direct, DialFailure.unreachable);
        client.retryNow();
        expect(count(direct), 3);
        link.receive(const HostRoutes(addresses: ['10.0.0.2:1']));
        flush();
        expect(routes.single.addresses, ['10.0.0.2:1']);
        client.addressesChanged();
        flush();
        expect(count(direct), 4);
        expect(calls[direct]![2].abandoned, isTrue);
        open(direct);
        client.addressesChanged();
        expect(count(direct), 4);
      });
    });

    test('直连被拒绝时继续用 relay', () {
      run(() {
        final link = fallback(retry: true);
        fail(direct, const ConnectionRejected(ConnectionRejectReason.unknownClient));
        expect((statuses.last, link.closed), (ConnectionStatus.open, false));
      });
    });
  });

  group('切到直连', () {
    late List<int> events;
    late List<int> snapshots;

    /// 已用 relay 打开会话，处理到第 8 个事件。
    FakeLink subscribed() {
      final link = fallback(retry: true);
      events = [];
      snapshots = [];
      client.subscribe(
        's',
        onSnapshot: (snapshot) => snapshots.add(snapshot.cursor),
        onEvent: (event) => events.add(event.seq),
      );
      link.reply<GetSnapshot>(const Snapshot(sessionId: 's', cursor: 7, entities: [], items: []));
      flush();
      link.reply<Subscribe>(const Subscribed(streamId: 'old', highWater: 7));
      link.receive(StreamData(streamId: 'old', event: turnStarted(8)));
      flush();
      return link;
    }

    test('订阅从处理到的位置接上，旧连接迟到的内容不重复，接上后关闭旧连接，状态不闪', () {
      run(() {
        final old = subscribed();
        final next = open(direct);
        expect(client.transport, direct);
        expect((next.request<Subscribe>().command as Subscribe).cursor, 8);
        expect(next.sent.whereType<Request>().where((item) => item.command is GetSnapshot), isEmpty);
        expect(old.closed, isFalse);
        old
          ..receive(StreamData(streamId: 'old', event: turnStarted(9)))
          ..receive(const ActivityUpdated(activity: ActivitySummary(sessionId: 's', waitingCount: 1)));
        next
          ..reply<Subscribe>(const Subscribed(streamId: 'new', highWater: 9))
          ..receive(StreamData(streamId: 'new', event: turnStarted(9)))
          ..receive(StreamData(streamId: 'new', event: turnStarted(10)))
          ..receive(const ActivityUpdated(activity: ActivitySummary(sessionId: 's', waitingCount: 2)));
        flush();
        expect(old.closed, isTrue);
        expect(
          [events, snapshots, activities],
          [
            [8, 9, 10],
            [7],
            [2],
          ],
        );
        expect(statuses, [ConnectionStatus.connecting, ConnectionStatus.open, ConnectionStatus.open]);
      });
    });

    test('从基础中继恢复直连后重新取首屏，不能沿用省略内容的游标', () {
      run(() {
        final old = fallback(
          host: const Welcome(
            versions: protocolVersions,
            version: 4,
            relayTier: RelayTier.ordinary,
            features: PeerFeatures(relayService: true, snapshotPaging: true),
          ),
          retry: true,
        );
        expect(client.ordinary, isTrue);
        final seen = <int>[];
        client.subscribe('s', onSnapshot: (s) => seen.add(s.cursor), onEvent: (_) {});
        old.reply<GetSnapshot>(const Snapshot(sessionId: 's', cursor: 7, entities: [], items: []));
        flush();
        old.reply<Subscribe>(const Subscribed(streamId: 'old', highWater: 7));
        flush();
        final next = open(direct);
        expect(client.ordinary, isFalse);
        expect(next.request<GetSnapshot>().command, isA<GetSnapshot>());
        next.reply<GetSnapshot>(const Snapshot(sessionId: 's', cursor: 8, entities: [], items: []));
        flush();
        expect(seen, [7, 8]);
        next.reply<Subscribe>(const Subscribed(streamId: 'new', highWater: 8));
        flush();
      });
    });

    test('在途的请求在旧连接上等结果，不重发，新请求走新连接', () {
      run(() {
        final old = fallback(retry: true);
        Turn? sent;
        client
            .request<Turn>(
              const SendTurn(sessionId: 's', text: '你好'),
              requestId: 'a',
            )
            .then((turn) => sent = turn);
        final next = open(direct);
        client.request<Ok>(const CancelTurn(sessionId: 's', turnId: 't')).ignore();
        clock.elapse(const Duration(minutes: 1));
        expect(old.closed, isFalse);
        expect(next.sent.whereType<Request>().single.command, isA<CancelTurn>());
        old.reply<SendTurn>(turnStarted(1).turn);
        flush();
        expect((sent?.id, old.closed), ('t1', true));
      });
    });

    test('旧连接没等到结果就断了，用同一个请求 ID 在新连接上重发', () {
      run(() {
        final old = fallback(retry: true);
        Turn? sent;
        client
            .request<Turn>(
              const SendTurn(sessionId: 's', text: '你好'),
              requestId: 'a',
            )
            .then((turn) => sent = turn);
        final next = open(direct);
        old.drop();
        flush();
        expect(next.request<SendTurn>().requestId, 'a');
        next.reply<SendTurn>(turnStarted(1).turn);
        flush();
        expect(sent?.id, 't1');
        expect(statuses.last, ConnectionStatus.open);
      });
    });

    test('还没读完的首屏改在新连接上读', () {
      run(() {
        final old = fallback(retry: true);
        final seen = <int>[];
        client.subscribe('s', onSnapshot: (snapshot) => seen.add(snapshot.cursor), onEvent: (_) {});
        final next = open(direct);
        old.reply<GetSnapshot>(const Snapshot(sessionId: 's', cursor: 7, entities: [], items: []));
        next.reply<GetSnapshot>(const Snapshot(sessionId: 's', cursor: 8, entities: [], items: []));
        flush();
        expect(seen, [8]);
        expect(old.sent.whereType<Request>().where((item) => item.command is Subscribe), isEmpty);
        next.reply<Subscribe>(const Subscribed(streamId: 'new', highWater: 8));
        flush();
        expect(old.closed, isTrue);
      });
    });

    test('切换后直连断了，正常重连', () {
      run(() {
        subscribed();
        final next = open(direct)..reply<Subscribe>(const Subscribed(streamId: 'new', highWater: 8));
        flush();
        next.drop();
        flush();
        expect(statuses.last, ConnectionStatus.reconnecting);
        clock.elapse(const Duration(seconds: 1));
        final again = fallback(retry: true);
        expect((again.request<Subscribe>().command as Subscribe).cursor, 8);
      });
    });
  });

  group('WebRTC', () {
    const host = Welcome(
      versions: protocolVersions,
      version: 4,
      features: PeerFeatures(snapshotPaging: true, directChannel: true),
    );
    const beforeFirst = Duration(seconds: 2);

    /// 已用上 relay，直连不通，第一次协商已经开始。
    FakeLink negotiating() {
      fail(direct, DialFailure.unreachable);
      final link = open(relay, host: host);
      clock.elapse(beforeFirst);
      expect(count(webRtc), 1);
      return link;
    }

    test('中继早于地址失败时只安排一次打洞，直连失败不打断它', () {
      run(() {
        final link = open(relay, host: host);
        clock.elapse(beforeFirst);
        fail(direct, DialFailure.unreachable);
        expect((count(webRtc), calls[webRtc]!.single.abandoned), (1, false));
        open(webRtc);
        expect((client.transport, link.closed), (webRtc, true));
      }, hasSignal: true);
    });

    test('旧版中继也同时拨，有直连能力才在旧连接上协商', () {
      run(() {
        clock.elapse(const Duration(seconds: 10));
        expect((count(webRtc), count(relay)), (0, 1));
        fallback(host: host);
        clock.elapse(beforeFirst - const Duration(milliseconds: 1));
        expect(count(webRtc), 0);
        clock.elapse(const Duration(milliseconds: 1));
        expect(count(webRtc), 1);
      });
      run(() {
        fallback();
        client.retryNow();
        clock.elapse(const Duration(hours: 1));
        expect(count(webRtc), 0);
      });
    });

    test('失败后按拉长的间隔重试，回到前台立即试，直连照常重试', () {
      run(() {
        negotiating();
        fail(webRtc, DialFailure.unreachable);
        for (final (wait, dials) in [(30, 2), (60, 3), (120, 4), (300, 5), (300, 6)]) {
          clock.elapse(Duration(seconds: wait) - const Duration(milliseconds: 1));
          expect(count(webRtc), dials - 1);
          clock.elapse(const Duration(milliseconds: 1));
          expect(count(webRtc), dials);
          fail(webRtc, DialFailure.unreachable);
          if (!calls[direct]!.last._result.isCompleted) fail(direct, DialFailure.unreachable);
        }
        expect(count(direct), greaterThan(4));
        client.retryNow();
        expect(count(webRtc), 7);
        expect(statuses, [ConnectionStatus.connecting, ConnectionStatus.open]);
      });
    });

    test('电脑换了地址时放弃旧的协商，重新来一次', () {
      run(() {
        negotiating();
        client.addressesChanged();
        flush();
        expect(calls[webRtc]!.single.abandoned, isTrue);
        clock.elapse(beforeFirst);
        expect(count(webRtc), 2);
      });
    });

    test('不支持时不再试，直到重新连上', () {
      run(() {
        final link = negotiating();
        fail(webRtc, const WebRtcUnsupported());
        client
          ..retryNow()
          ..addressesChanged();
        clock.elapse(const Duration(hours: 1));
        expect(count(webRtc), 1);
        link.drop();
        clock.elapse(const Duration(seconds: 1));
        fallback(host: host);
        clock.elapse(beforeFirst);
        expect(count(webRtc), 2);
      });
    });

    test('在 relay 连接上交换 offer 和 answer，换了途径不重发', () {
      run(() {
        final link = negotiating();
        String? answer;
        client.openDirectChannel('offer').then((value) => answer = value);
        expect((link.request<OpenDirectChannel>().command as OpenDirectChannel).offer, 'offer');
        link.reply<OpenDirectChannel>(const DirectChannelAnswer(answer: 'answer'));
        flush();
        expect(answer, 'answer');

        Object? error;
        client.openDirectChannel('再来').then<void>((_) {}, onError: (Object value) => error = value);
        client.retryNow();
        final next = open(direct, host: host);
        link.drop();
        flush();
        expect(error, isA<Disconnected>());
        expect(next.sent.whereType<Request>(), isEmpty);
        expect(client.openDirectChannel('直连上'), throwsA(isA<Disconnected>()));
        flush();
      });
    });

    test('打通后从处理到的位置接上，关闭 relay，状态不闪，直连继续试', () {
      run(() {
        final old = negotiating();
        final seen = <int>[];
        client.subscribe('s', onSnapshot: (_) {}, onEvent: (event) => seen.add(event.seq));
        old.reply<GetSnapshot>(const Snapshot(sessionId: 's', cursor: 7, entities: [], items: []));
        flush();
        old.reply<Subscribe>(const Subscribed(streamId: 'old', highWater: 7));
        old.receive(StreamData(streamId: 'old', event: turnStarted(8)));
        flush();
        final next = open(webRtc, host: host);
        expect((client.transport, client.address), (webRtc, null));
        expect((next.request<Subscribe>().command as Subscribe).cursor, 8);
        old.receive(StreamData(streamId: 'old', event: turnStarted(9)));
        next
          ..reply<Subscribe>(const Subscribed(streamId: 'new', highWater: 9))
          ..receive(StreamData(streamId: 'new', event: turnStarted(9)));
        flush();
        expect((seen.join(','), old.closed), ('8,9', true));
        expect(statuses.sublist(1), [ConnectionStatus.open, ConnectionStatus.open]);

        final dials = count(direct);
        fail(direct, DialFailure.unreachable);
        clock.elapse(const Duration(seconds: 30));
        expect(count(direct), dials + 1);
        expect((count(relay), count(webRtc)), (1, 1));
        open(direct, host: host).reply<Subscribe>(const Subscribed(streamId: 'direct', highWater: 9));
        flush();
        expect((client.transport, next.closed), (direct, true));
      });
    });

    test('协商时直连成功就换到直连，relay 断开或移除电脑也放弃协商', () {
      run(() {
        negotiating();
        client.retryNow();
        open(direct, host: host);
        expect((client.transport, calls[webRtc]!.single.abandoned), (direct, true));
        final late = calls[webRtc]!.single.connect();
        flush();
        expect(late.closed, isTrue);
      });
      run(() {
        negotiating().drop();
        flush();
        expect(calls[webRtc]!.single.abandoned, isTrue);
      });
      run(() {
        negotiating();
        client.close();
        flush();
        expect(calls[webRtc]!.single.abandoned, isTrue);
      });
    });

    test('打洞通道断开后立即同时拨直连和中继', () {
      run(() {
        negotiating();
        final link = open(webRtc, host: host);
        final before = (count(direct), count(relay));
        link.drop();
        flush();
        expect(statuses.last, ConnectionStatus.reconnecting);
        expect((count(direct), count(relay)), (before.$1 + 1, before.$2 + 1));
        fail(direct, DialFailure.unreachable);
        expect(count(relay), before.$2 + 1);
        clock.elapse(const Duration(minutes: 1));
        expect(count(webRtc), 1);
      });
    });

    test('刚用上就断的，下次协商等得更久；用稳定后断的很快再试', () {
      run(() {
        negotiating();
        var dials = 1;
        for (final wait in [30, 60, 120]) {
          open(webRtc, host: host).drop();
          flush();
          fallback(host: host);
          clock.elapse(Duration(seconds: wait) - const Duration(milliseconds: 1));
          expect(count(webRtc), dials);
          clock.elapse(const Duration(milliseconds: 1));
          expect(count(webRtc), ++dials);
        }
        final link = open(webRtc, host: host);
        clock.elapse(const Duration(minutes: 1));
        link.drop();
        flush();
        fallback(host: host);
        clock.elapse(beforeFirst);
        expect(count(webRtc), ++dials);
      });
    });

    test('在后台升级后，旧连接悄悄断了，回到前台能发现，在途的请求在新连接上重发', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        final old = open(relay, host: beating);
        clock.elapse(beforeFirst);
        Turn? sent;
        client
            .request<Turn>(
              const SendTurn(sessionId: 's', text: '你好'),
              requestId: 'a',
            )
            .then((turn) => sent = turn);
        client.pause();
        final next = open(webRtc, host: beating);
        clock.elapse(const Duration(minutes: 5));
        expect((client.transport, old.closed, pings(old)), (webRtc, false, 0));

        client.resume();
        next.receive(const Pong());
        clock.elapse(const Duration(seconds: 10));
        expect((old.closed, next.closed), (true, false));
        expect(next.request<SendTurn>().requestId, 'a');
        next.reply<SendTurn>(turnStarted(1).turn);
        flush();
        expect(sent?.id, 't1');
        expect(statuses.last, ConnectionStatus.open);
      });
    });

    test('在后台升级后不做心跳，回到前台在新连接上开始，断了直连和 relay 都能恢复', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        final first = open(relay, host: beating);
        clock.elapse(beforeFirst);
        client.pause();
        final next = open(webRtc, host: beating);
        clock.elapse(const Duration(minutes: 5));
        expect((client.transport, pings(first), pings(next)), (webRtc, 0, 0));

        final before = (count(direct), count(relay));
        client
          ..resume()
          ..retryNow();
        expect(pings(next), 1);
        clock.elapse(const Duration(seconds: 10));
        expect((next.closed, statuses.last), (true, ConnectionStatus.reconnecting));
        expect(count(direct), greaterThan(before.$1));
        expect(count(relay), before.$2 + 1);
        final again = fallback(host: beating);
        clock.elapse(const Duration(seconds: 15));
        expect((client.transport, pings(again)), (relay, 1));
      });
    });
  });

  group('手机的网络变了', () {
    const settle = Duration(seconds: 1);

    /// 通知后等到处理完。
    void change() {
      client.networkChanged();
      clock.elapse(settle);
    }

    void failAll() {
      for (final transport in [direct, relay]) {
        if (!calls[transport]!.last._result.isCompleted) fail(transport, DialFailure.unreachable);
      }
    }

    /// 一直连不上，直到两条路都退到最长的间隔，并且刚失败过一次。
    void backedOff() {
      for (var second = 0; second < 60; second++) {
        failAll();
        clock.elapse(const Duration(seconds: 1));
      }
      while (calls[relay]!.last._result.isCompleted) {
        clock.elapse(const Duration(milliseconds: 100));
      }
      failAll();
    }

    test('等待重试时立即重试，间隔从头算。收不到通知时 relay 最多等 10 秒', () {
      run(() {
        backedOff();
        var dials = count(relay);
        clock.elapse(const Duration(milliseconds: 9900));
        expect(count(relay), dials);
        clock.elapse(const Duration(milliseconds: 100));
        expect(count(relay), ++dials);

        failAll();
        final directs = count(direct);
        change();
        expect((count(direct), count(relay)), (directs + 1, ++dials));
        failAll();
        clock.elapse(const Duration(seconds: 1));
        expect(count(relay), ++dials);
        expect(count(direct), directs + 2);
      });
    });

    test('在旧网络上还没拨完的放弃，立即重新拨', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        change();
        expect(count(relay), 2);
        expect(calls[relay]!.first.abandoned, isTrue);
        fallback();
        expect(client.transport, relay);
      });
    });

    test('短时间内的多次通知只拨一次，一直有通知也不会推迟', () {
      run(() {
        for (var i = 0; i < 9; i++) {
          client.networkChanged();
          clock.elapse(const Duration(milliseconds: 100));
        }
        expect(count(direct), 1);
        clock.elapse(const Duration(milliseconds: 100));
        expect(count(direct), 2);
        clock.elapse(const Duration(seconds: 5));
        expect((count(direct), count(relay)), (2, 2));
      });
    });

    test('被 relay 限流时仍等够 1 分钟，直连照常', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        fail(relay, DialFailure.relayLimited);
        change();
        expect((count(direct), count(relay)), (3, 1));
        clock.elapse(const Duration(milliseconds: 58900));
        expect(count(relay), 1);
        clock.elapse(const Duration(milliseconds: 100));
        expect(count(relay), 2);
      });
    });

    test('连接还能用时不断开，在途的请求照常拿到结果', () {
      run(() {
        final link = open(direct, host: beating);
        Turn? sent;
        client.request<Turn>(const SendTurn(sessionId: 's', text: '你好')).then((turn) => sent = turn);
        change();
        expect(pings(link), 1);
        link.receive(const Pong());
        clock.elapse(const Duration(seconds: 40));
        link.reply<SendTurn>(turnStarted(1).turn);
        flush();
        expect((sent?.id, link.closed), ('t1', false));
        expect((count(direct), count(relay)), (1, 1));
        expect(statuses, [ConnectionStatus.connecting, ConnectionStatus.open]);
      });
    });

    test('直连或 WebRTC 不通了，10 秒后断开，尽快回到 relay', () {
      run(() {
        final link = open(direct, host: beating);
        change();
        clock.elapse(const Duration(seconds: 10));
        expect((link.closed, statuses.last), (true, ConnectionStatus.reconnecting));
        clock.elapse(const Duration(seconds: 1));
        fallback(host: beating);
        expect(client.transport, relay);
      });
      run(() {
        fail(direct, DialFailure.unreachable);
        fallback(host: beating);
        clock.elapse(const Duration(seconds: 2));
        final link = open(webRtc, host: beating);
        final directs = count(direct);
        change();
        expect((count(direct), count(relay)), (directs + 1, 1));
        clock.elapse(const Duration(seconds: 10));
        expect((link.closed, count(relay)), (true, 2));
        // 才用了几秒，但不是它不稳定，新网络上照常很快再试。
        fallback(host: beating);
        clock.elapse(const Duration(seconds: 2));
        expect(count(webRtc), 2);
      });
    });

    test('正在用 relay 时立即再试直连，随后重新协商 WebRTC，不等升级间隔', () {
      run(() {
        final link = fallback(host: beating);
        for (var second = 0; second < 1000; second++) {
          for (final transport in [direct, webRtc]) {
            if (calls[transport]!.lastOrNull?._result.isCompleted == false) fail(transport, DialFailure.unreachable);
          }
          link.receive(const Pong());
          clock.elapse(const Duration(seconds: 1));
        }
        final before = (count(direct), count(webRtc));
        change();
        link.receive(const Pong());
        expect(count(direct), before.$1 + 1);
        clock.elapse(const Duration(seconds: 2));
        expect(count(webRtc), before.$2 + 1);

        // 协商到一半又换了网络。
        change();
        expect((calls[direct]!.last.abandoned, calls[webRtc]!.last.abandoned), (false, true));
        clock.elapse(const Duration(seconds: 2));
        expect((count(direct), count(webRtc)), (before.$1 + 2, before.$2 + 2));
        expect((link.closed, count(relay)), (false, 1));
      });
    });

    test('App 在后台时不拨号也不做心跳，回到前台立即处理', () {
      run(() {
        final link = fallback(host: beating);
        client.networkChanged();
        client.pause();
        change();
        clock.elapse(const Duration(hours: 1));
        expect((pings(link), count(direct), count(relay), count(webRtc)), (0, 1, 1, 0));
        link.drop();
        flush();
        change();
        clock.elapse(const Duration(hours: 1));
        expect((count(direct), count(relay)), (1, 1));
        client.resume();
        expect((count(direct), count(relay)), (2, 2));
      });
      run(() {
        final link = open(direct, host: beating);
        client.pause();
        clock.elapse(const Duration(minutes: 1));
        client.resume();
        expect(pings(link), 1);
      });
    });

    test('在后台等够限流时间的，回到前台立即重试，没等够的继续等', () {
      run(() {
        fail(direct, DialFailure.unreachable);
        fail(relay, DialFailure.relayLimited);
        client.pause();
        clock.elapse(const Duration(seconds: 30));
        client.resume();
        expect(count(relay), 1);
        client.pause();
        clock.elapse(const Duration(minutes: 1));
        expect(count(relay), 1);
        client.resume();
        fail(direct, DialFailure.unreachable);
        expect(count(relay), 2);
      });
    });
  });
}
