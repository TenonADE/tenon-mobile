import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/dial.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_link.dart';

const projects = ListProjectsResult(projects: []);
const sessions = ListSessionsResult(sessions: []);

TurnStarted turnStarted(int seq) => TurnStarted(
  sessionId: 's',
  seq: seq,
  turn: Turn(
    id: 't$seq',
    runId: 'r',
    text: '',
    config: SessionConfig.fromJson(const <String, Object?>{'permissionMode': 'auto', 'planMode': false}),
    status: ExecutionStatus.running,
  ),
);

void main() {
  late List<FakeLink> links;
  late List<ConnectionStatus> statuses;
  late List<ListChangedList> changes;
  late List<Object?> activities;
  late DaemonClient client;

  /// 前几次拨号失败，之后成功。
  var failures = 0;

  setUp(() {
    links = [];
    statuses = [];
    changes = [];
    activities = [];
    failures = 0;
    client = DaemonClient(
      dial: (_) async {
        if (failures > 0) {
          failures--;
          throw DialFailure.unreachable;
        }
        links.add(FakeLink());
        return links.last;
      },
      onStatus: (status, _) => statuses.add(status),
      onListChanged: changes.add,
      onActivities: (list) => activities.add([for (final item in list) (item.sessionId, item.waitingCount)]),
      retryDelays: const [Duration.zero],
    );
  });
  tearDown(() => client.close());

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));

  Future<FakeLink> open() async {
    client.start();
    await settle();
    links.last.receive(welcome);
    await settle();
    return links.last;
  }

  test('先握手，之后才能发命令', () async {
    client.start();
    await settle();
    final hello = links.single.sent.single as Hello;
    expect(hello.features!.toJson(), {
      'sessionManagement': true,
      'sessionCollaboration': true,
      'questionBatches': true,
      'sessionActivity': true,
      'snapshotPaging': true,
    });
    await expectLater(client.request<ListProjectsResult>(const ListProjects()), throwsA(isA<Disconnected>()));
    links.single.receive(welcome);
    await settle();
    expect(statuses, [ConnectionStatus.connecting, ConnectionStatus.open]);
  });

  test('双方都声明的能力才能用，每次连接重新确认', () async {
    bool batches() => client.supports((features) => features.questionBatches);
    expect(batches(), isFalse);
    await open();
    expect(batches(), isTrue);
    // 电脑支持但手机没有声明的不算。
    expect(client.supports((features) => features.topics), isFalse);
    links.last.drop();
    await settle();
    expect(batches(), isTrue);
    links.last.receive(oldWelcome);
    await settle();
    expect(batches(), isFalse);
    const answers = QuestionBatchAnswers(itemId: 'q', results: [BatchResult(option: 0)]);
    await expectLater(
      client.request<Turn>(const SendTurn(sessionId: 's', text: '', answers: answers)),
      throwsA(isA<RequestFailed>().having((error) => error.isCode('PeerUnsupported'), 'PeerUnsupported', isTrue)),
    );
    expect(links.last.sent, hasLength(1));
  });

  test('按 requestId 匹配响应，与到达顺序无关', () async {
    final link = await open();
    final first = client.request<ListProjectsResult>(const ListProjects());
    final second = client.request<ListSessionsResult>(const ListSessions());
    link.reply<ListSessions>(sessions);
    link.reply<ListProjects>(projects);
    expect((await first).projects, isEmpty);
    expect((await second).sessions, isEmpty);
  });

  test('列表和推送里的活动摘要按到达顺序交付', () async {
    final link = await open();
    client.request<ListSessionsResult>(const ListSessions()).ignore();
    link
      ..receive(const ActivityUpdated(activity: ActivitySummary(sessionId: 'a', waitingCount: 1)))
      ..reply<ListSessions>(
        const ListSessionsResult(
          sessions: [],
          activities: [ActivitySummary(sessionId: 'a', waitingCount: 2)],
        ),
      )
      ..receive(const ActivityUpdated(activity: ActivitySummary(sessionId: 'a', waitingCount: 3)));
    await settle();
    expect(activities, [
      [('a', 1)],
      [('a', 2)],
      [('a', 3)],
    ]);
  });

  test('拨号失败时记下原因，连上后清空', () async {
    failures = 1;
    await open();
    expect(client.failure, isNull);
    failures = 1000000;
    links.last.drop();
    await settle();
    expect(client.failure, DialFailure.unreachable);
  });

  test('错误、类型不符和读不懂的响应都让请求失败', () async {
    final link = await open();
    final failed = client.request<ListProjectsResult>(const ListProjects());
    link.receive(
      Error(
        requestId: link.request<ListProjects>().requestId,
        error: const CommandError(code: 'NotFound', message: '没有'),
      ),
    );
    await expectLater(failed, throwsA(isA<RequestFailed>()));

    final mismatched = client.request<ListProjectsResult>(const ListProjects());
    link.reply<ListProjects>(sessions);
    await expectLater(mismatched, throwsFormatException);

    for (final result in [
      {'type': 'FromTheFuture'},
      {'type': 'ListProjectsResult'},
    ]) {
      final unreadable = client.request<ListProjectsResult>(const ListProjects());
      link.receiveJson({'type': 'Response', 'requestId': link.request<ListProjects>().requestId, 'result': result});
      await expectLater(unreadable, throwsFormatException);
    }
    // 与请求无关的陌生消息直接跳过。
    link.receiveJson({'type': 'FromTheFuture'});
    link.receive(const ListChanged(list: ListChangedList.sessions));
    await settle();
    expect(changes, [ListChangedList.sessions]);
  });

  for (final (name, lose) in [('对方关闭', (FakeLink link) => link.drop()), ('解密失败', (FakeLink link) => link.fail())]) {
    test('$name时结束等待中的请求，并自动重连', () async {
      final link = await open();
      final pending = client.request<ListProjectsResult>(const ListProjects());
      failures = 2;
      lose(link);
      await expectLater(pending, throwsA(isA<Disconnected>()));
      await settle();
      expect(link.closed, isTrue);
      expect(links, hasLength(2));
      links.last.receive(welcome);
      await settle();
      expect(statuses.last, ConnectionStatus.open);
      expect(statuses.skip(2).toSet(), {ConnectionStatus.reconnecting, ConnectionStatus.open});
    });
  }

  test('版本不兼容时不再重试', () async {
    client.start();
    await settle();
    links.single.receive(const Reject(versions: VersionRange(min: 9, max: 9), reason: 'no-common-version'));
    await settle();
    expect(statuses.last, ConnectionStatus.incompatible);
    expect(links, hasLength(1));
    expect(links.single.closed, isTrue);
  });

  group('订阅会话', () {
    late List<int> events;
    late List<int> snapshots;
    late void Function() cancel;

    Future<FakeLink> subscribe() async {
      final link = await open();
      events = [];
      snapshots = [];
      cancel = client.subscribe(
        's',
        onSnapshot: (snapshot) => snapshots.add(snapshot.cursor),
        onEvent: (event) => events.add(event.seq),
      );
      await settle();
      link.reply<GetSnapshot>(const Snapshot(sessionId: 's', cursor: 7, entities: [], items: []));
      await settle();
      link.reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 7));
      await settle();
      return link;
    }

    test('先取快照，再从快照的位置订阅并给额度，用掉一半后补发', () async {
      final link = await subscribe();
      expect(snapshots, [7]);
      expect((link.request<Subscribe>().command as Subscribe).cursor, 7);
      expect((link.sent.last as Credit).credit, 64);
      for (var seq = 8; seq < 40; seq++) {
        link.receive(StreamData(streamId: 'a', event: turnStarted(seq)));
      }
      await settle();
      expect(events, [for (var seq = 8; seq < 40; seq++) seq]);
      expect(link.sent.whereType<Credit>().map((item) => item.credit), [64, 32]);
    });

    test('重连后从处理到的位置继续，不重取快照', () async {
      final link = await subscribe();
      link.receive(StreamData(streamId: 'a', event: turnStarted(8)));
      await settle();
      link.drop();
      await settle();
      links.last.receive(welcome);
      await settle();
      expect((links.last.request<Subscribe>().command as Subscribe).cursor, 8);
      expect(links.last.sent.whereType<Request>().where((item) => item.command is GetSnapshot), isEmpty);
    });

    test('收到 SnapshotRequired 时只重取最近一段，从新的位置订阅', () async {
      final link = await subscribe();
      link.receive(
        const StreamData(
          streamId: 'a',
          event: SnapshotRequired(sessionId: 's', seq: 9000),
        ),
      );
      await settle();
      expect((link.request<GetSnapshot>().command as GetSnapshot).limit, DaemonClient.pageSize);
      link.reply<GetSnapshot>(const Snapshot(sessionId: 's', cursor: 9000, entities: [], items: []));
      await settle();
      expect(snapshots, [7, 9000]);
      expect((link.request<Subscribe>().command as Subscribe).cursor, 9000);
    });

    test('电脑不支持分页时不取整份快照，也不订阅', () async {
      client.start();
      await settle();
      links.last.receive(oldWelcome);
      client.subscribe('s', onSnapshot: (_) => fail('不该收到'), onEvent: (_) => fail('不该收到'));
      await settle();
      expect(links.last.sent.whereType<Request>(), isEmpty);
    });

    test('取消后通知电脑，不再交付事件', () async {
      final link = await subscribe();
      cancel();
      expect((link.request<Unsubscribe>().command as Unsubscribe).streamId, 'a');
      link.receive(StreamData(streamId: 'a', event: turnStarted(8)));
      await settle();
      expect(events, isEmpty);
    });
  });
}
