import 'package:fake_async/fake_async.dart';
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
      dial: directOnly(() async {
        if (failures > 0) {
          failures--;
          throw DialFailure.unreachable;
        }
        links.add(FakeLink());
        return links.last;
      }),
      onStatus: (status, _) => statuses.add(status),
      onRoutes: (_) {},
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

  test('没有协商 attachments 时不发 ReadAttachment', () async {
    final link = await open();
    await expectLater(
      client.request(const ReadAttachment(attachmentId: 'a')),
      throwsA(isA<RequestFailed>().having((error) => error.isCode('PeerUnsupported'), 'unsupported', isTrue)),
    );
    expect(link.sent.whereType<Request>(), isEmpty);
  });

  test('没协商 remoteRun 时不发远端命令，避免退回同名本机 Agent', () async {
    final link = await open();
    const remote = RemoteTarget(peerId: 'other');
    for (final command in const <Command>[
      ListRemoteRuntimes(),
      CreateSession(runtimeId: 'r', remote: remote),
      Handoff(sessionId: 's', toRuntimeId: 'r', remote: remote),
      ListCommands(runtimeId: 'r', remote: remote),
    ]) {
      await expectLater(
        client.request(command),
        throwsA(isA<RequestFailed>().having((error) => error.isCode('PeerUnsupported'), 'unsupported', isTrue)),
      );
    }
    expect(link.sent.whereType<Request>(), isEmpty);
  });

  test('未协商项目设置或无背景时不发送对应修改', () async {
    final link = await open();
    for (final command in const <Command>[
      UpdateProject(projectId: 'p', avatarShape: ProjectAvatarShape.roundedSquare),
      UpdateProject(projectId: 'p', avatarNoBackground: true),
      AddProject(path: '/p', settings: ProjectSettings(avatarNoBackground: true)),
    ]) {
      await expectLater(
        client.request(command),
        throwsA(isA<RequestFailed>().having((error) => error.isCode('PeerUnsupported'), 'unsupported', isTrue)),
      );
    }
    expect(link.sent.whereType<Request>(), isEmpty);
  });

  test('先握手，之后才能发命令', () async {
    client.start();
    await settle();
    final hello = links.single.sent.single as Hello;
    expect(hello.features!.toJson(), {
      'plugins': true,
      'remoteRun': true,
      'builtinPlugins': true,
      'superAgentSettings': true,
      'pluginPanels': true,
      'displaySettings': true,
      'agentApproval': true,
      'assistSettings': true,
      'inputSuggestions': true,
      'instructionSettings': true,
      'questionCards': true,
      'proxySettings': true,
      'contextRefresh': true,
      'projectAvatars': true,
      'projectRemoval': true,
      'projectDirectories': true,
      'projectSetup': true,
      'avatarNoBackground': true,
      'sessionManagement': true,
      'sessionWorktree': true,
      'readSync': true,
      'sessionDeletion': true,
      'sessionImport': true,
      'sessionOrganization': true,
      'sessionCollaboration': true,
      'questionBatches': true,
      'questionSkipping': true,
      'backgroundTasks': true,
      'sessionActivity': true,
      'sessionOverview': true,
      'snapshotPaging': true,
      'sessionImages': true,
      'artifactFiles': true,
      'unifiedWorkbench': true,
      'resourceAccess': true,
      'attachments': true, // 上传和读取附件。
      'heartbeat': true,
      'relayService': true,
      'hostRoutes': true,
      'directChannel': true,
      'directAssist': true,
      'topics': true,
      'partners': true,
      'inputCommands': true,
      'fileSearch': true,
      'remoteProjects': true,
      'steerReferences': true,
      'favoriteModels': true,
      'logExport': true,
      'messageSearch': true,
      'usageHistory': true,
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
    expect(client.supports((features) => features.fileSearch), isTrue);
    expect(client.supports((features) => features.remoteProjects), isFalse);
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

  test('请求超过一帧时返回 FrameTooLarge，不写入也不断开连接', () async {
    final link = await open();
    await expectLater(
      client.request<Turn>(SendTurn(sessionId: 's', text: '长' * (400 * 1024))),
      throwsA(isA<RequestFailed>().having((error) => error.isCode('FrameTooLarge'), 'FrameTooLarge', isTrue)),
    );
    expect(link.sent.whereType<Request>(), isEmpty);
    expect(link.closed, isFalse);
    final next = client.request<ListProjectsResult>(const ListProjects());
    link.reply<ListProjects>(projects);
    expect((await next).projects, isEmpty);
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

  const beating = Welcome(versions: protocolVersions, version: 4, features: PeerFeatures(heartbeat: true));

  /// 用假时钟连上电脑。
  void run(void Function(FakeAsync clock) body, {Welcome host = beating}) => fakeAsync((clock) {
    client.start();
    clock.flushMicrotasks();
    links.last.receive(host);
    clock.flushMicrotasks();
    body(clock);
    client.close();
    clock.flushMicrotasks();
    expect(clock.pendingTimers, isEmpty);
  });

  for (final (name, lose) in [('对方关闭', (FakeLink link) => link.drop()), ('解密失败', (FakeLink link) => link.fail())]) {
    test('$name时结束等待中的请求，并自动重连', () {
      run(host: welcome, (clock) {
        final link = links.single;
        Object? failure;
        client
            .request<ListProjectsResult>(const ListProjects())
            .then<void>(
              (_) => fail('断线时请求不应成功'),
              onError: (Object error) {
                failure = error;
              },
            );
        failures = 2;
        lose(link);
        clock.elapse(Duration.zero);
        expect(failure, isA<Disconnected>());
        expect(link.closed, isTrue);
        expect(failures, 0);
        expect(links, hasLength(2));
        links.last.receive(welcome);
        clock.flushMicrotasks();
        expect(statuses.last, ConnectionStatus.open);
        expect(statuses.skip(2).toSet(), {ConnectionStatus.reconnecting, ConnectionStatus.open});
      });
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

  group('心跳', () {
    int pings() => links.last.sent.whereType<Ping>().length;

    test('协商到后停掉自带的 ping，每 15 秒发一次，不论有没有其他消息', () {
      run((clock) {
        expect(links.last.pinging, isFalse);
        expect(pings(), 0);
        for (var second = 1; second <= 60; second++) {
          clock.elapse(const Duration(seconds: 1));
          links.last.receive(const ListChanged(list: ListChangedList.projects));
          clock.flushMicrotasks();
          expect(pings(), second ~/ 15);
        }
        expect(links, hasLength(1));
      });
    });

    test('45 秒没收到任何消息就断开重连，读不懂的消息也算收到', () {
      run((clock) {
        clock.elapse(const Duration(seconds: 40));
        links.last.receiveJson({'type': 'FromTheFuture'});
        clock.elapse(const Duration(seconds: 40));
        links.last.receiveJson({'type': 'Response'});
        clock.elapse(const Duration(milliseconds: 44900));
        expect(statuses.last, ConnectionStatus.open);
        clock.elapse(const Duration(milliseconds: 200));
        expect(links.first.closed, isTrue);
        expect(links, hasLength(2));
        expect(statuses.last, ConnectionStatus.reconnecting);
        links.last.receive(beating);
        clock.elapse(const Duration(seconds: 15));
        expect(statuses.last, ConnectionStatus.open);
        expect(pings(), 1);
      });
    });

    test('切到后台停掉计时，回来立即发 Ping，3 秒内没有任何消息就重连', () {
      run((clock) {
        client.pause();
        clock.elapse(const Duration(minutes: 5));
        expect((pings(), links.length), (0, 1));
        client.resume();
        expect(pings(), 1);
        clock.elapse(const Duration(milliseconds: 2999));
        expect(links, hasLength(1));
        clock.elapse(const Duration(milliseconds: 1));
        expect(links.first.closed, isTrue);
        expect(links, hasLength(2));
      });
    });

    test('回来后收到消息就恢复平常的时限', () {
      run((clock) {
        client.pause();
        clock.elapse(const Duration(minutes: 1));
        client.resume();
        clock.elapse(const Duration(seconds: 2));
        links.last.receive(const Pong());
        clock.elapse(const Duration(seconds: 44));
        expect(links, hasLength(1));
        expect(pings(), 1 + 3);
        clock.elapse(const Duration(seconds: 2));
        expect(links, hasLength(2));
      });
    });

    test('切到后台时正在重连，连上后不计时，回到前台才开始', () {
      run((clock) {
        links.last.drop();
        clock.elapse(Duration.zero);
        client.pause();
        links.last.receive(beating);
        clock.elapse(const Duration(minutes: 5));
        expect((links.length, links.last.pinging, pings()), (2, false, 0));
        client.resume();
        expect(pings(), 1);
      });
    });

    test('没协商到时保持自带的 ping，不发也不计时', () {
      run(host: welcome, (clock) {
        client
          ..pause()
          ..resume();
        clock.elapse(const Duration(minutes: 5));
        expect((links.length, links.last.pinging, pings()), (1, true, 0));
      });
    });
  });

  group('订阅会话', () {
    late List<int> events;
    late List<int> snapshots;
    late List<bool> live;
    late List<Exception> failures;
    late void Function() cancel;

    Future<FakeLink> subscribe() async {
      final link = await open();
      events = [];
      snapshots = [];
      live = [];
      failures = [];
      cancel = client.subscribe(
        's',
        onSnapshot: (snapshot) => snapshots.add(snapshot.cursor),
        onEvent: (event) => events.add(event.seq),
        onLive: (value) => live.add(value),
        onFailed: failures.add,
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

    test('断线后不算最新，重连后补齐订阅时的最新位置才算', () async {
      final link = await subscribe();
      expect(live, [true]);
      link.drop();
      await settle();
      expect(live, [true, false]);
      final next = links.last..receive(welcome);
      await settle();
      next.reply<Subscribe>(const Subscribed(streamId: 'b', highWater: 9));
      await settle();
      next.receive(StreamData(streamId: 'b', event: turnStarted(8)));
      await settle();
      expect(live, [true, false]);
      next.receive(StreamData(streamId: 'b', event: turnStarted(9)));
      await settle();
      expect(live, [true, false, true]);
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

    test('重连后续传位置失效时重取首屏再订阅，仍失败就停下，不来回重试', () async {
      final link = await subscribe();
      link.drop();
      await settle();
      final next = links.last..receive(welcome);
      await settle();
      Future<void> refuse() async {
        next.receive(
          Error(
            requestId: next.request<Subscribe>().requestId,
            error: const CommandError(code: 'InvalidCursor', message: ''),
          ),
        );
        await settle();
      }

      await refuse();
      expect((next.request<GetSnapshot>().command as GetSnapshot).limit, DaemonClient.pageSize);
      next.reply<GetSnapshot>(const Snapshot(sessionId: 's', cursor: 3, entities: [], items: []));
      await settle();
      expect(snapshots, [7, 3]);
      expect((next.request<Subscribe>().command as Subscribe).cursor, 3);
      final count = next.sent.length;
      expect(failures, isEmpty);
      await refuse();
      expect(next.sent, hasLength(count));
      expect((failures.single as RequestFailed).isCode('InvalidCursor'), isTrue);
      expect(live.last, isFalse);
    });

    test('电脑不支持分页时不取整份快照，也不订阅', () async {
      client.start();
      await settle();
      links.last.receive(oldWelcome);
      Exception? failure;
      client.subscribe(
        's',
        onSnapshot: (_) => fail('不该收到'),
        onEvent: (_) => fail('不该收到'),
        onFailed: (error) => failure = error,
      );
      await settle();
      expect(links.last.sent.whereType<Request>(), isEmpty);
      expect((failure! as RequestFailed).isCode('PeerUnsupported'), isTrue);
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
