import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/batch_draft.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_link.dart';
import 'items.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<FakeLink> links;
  late DaemonClient client;
  late Conversation conversation;

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));

  FakeLink link() => links.last;

  Future<void> receive(SessionEvent event) async {
    link().receive(StreamData(streamId: 'a', event: event));
    await settle();
  }

  Future<void> fail<C extends Command>(String code) async {
    link().receive(
      Error(
        requestId: link().request<C>().requestId,
        error: CommandError(code: code, message: ''),
      ),
    );
    await settle();
  }

  Iterable<Request> sent<C extends Command>() =>
      links.expand((link) => link.sent).whereType<Request>().where((item) => item.command is C);

  /// 断线并重新连上。
  Future<void> reconnect([Welcome host = welcome]) async {
    link().drop();
    await settle();
    link().receive(host);
    await settle();
  }

  Future<void> open({
    String? running,
    List<SessionItem> items = const [AgentMessageItem(id: 'a', turnId: 't', status: ItemStatus.running, text: '旧')],
    Welcome host = welcome,
    String? before,
    int limit = DaemonClient.pageSize,
  }) async {
    client.start();
    await settle();
    link().receive(host);
    await settle();
    conversation.open(limit: limit);
    await settle();
    link().reply<GetSnapshot>(snapshot(1, items, running: running, before: before));
    await settle();
    link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 1));
    await settle();
  }

  setUp(() {
    links = [];
    client = DaemonClient(
      dial: directOnly(() async {
        links.add(FakeLink());
        return links.last;
      }),
      // 与 Computer 一致。
      onStatus: (status, _) {
        if (status == ConnectionStatus.open) conversation.confirm();
      },
      onRoutes: (_) {},
      onListChanged: (_) {},
      onActivities: (_) {},
      retryDelays: const [Duration.zero],
    );
    conversation = Conversation(client, 's');
  });
  tearDown(() => client.close());

  test('空闲时开始新一轮，确认后才清空输入', () async {
    await open();
    conversation.draft.text = ' 你好 ';
    conversation.send();
    conversation.send();
    await settle();
    expect(sent<SendTurn>(), hasLength(1));
    expect((link().request<SendTurn>().command as SendTurn).text, '你好');
    expect(conversation.sending, isTrue);
    expect(conversation.draft.text, isNotEmpty);
    link().reply<SendTurn>(turn('t', ExecutionStatus.running));
    await settle();
    expect(conversation.sending, isFalse);
    expect(conversation.draft.text, isEmpty);
  });

  test('进行中插话到当前这一轮', () async {
    await open(running: 't1');
    conversation.draft.text = '再快点';
    conversation.send();
    await settle();
    expect((link().request<SteerTurn>().command as SteerTurn).turnId, 't1');
    expect(sent<SendTurn>(), isEmpty);
  });

  test('插话时这一轮刚好结束，改为开始新一轮', () async {
    await open(running: 't1');
    conversation.draft.text = '再快点';
    conversation.send();
    await settle();
    await fail<SteerTurn>('TurnNotActive');
    await receive(ended(2, 't1'));
    expect((link().request<SendTurn>().command as SendTurn).text, '再快点');
    expect(link().request<SendTurn>().requestId, link().request<SteerTurn>().requestId);
  });

  test('被拒绝时保留输入并说明原因，不自动重发', () async {
    await open();
    conversation.draft.text = '你好';
    conversation.send();
    await settle();
    await fail<SendTurn>('TurnBusy');
    expect(conversation.draft.text, '你好');
    expect(conversation.sending, isFalse);
    expect(conversation.failure!.unconfirmed, isFalse);
    expect(sent<SendTurn>(), hasLength(1));
  });

  for (final running in [null, 't1']) {
    test('超长内容在${running == null ? '发送' : '插话'}前拦截，保留输入，改短后可以再发', () async {
      await open(running: running);
      // 按 UTF-8 字节算超出，按字数算没有。
      final text = '长' * (400 * 1024);
      conversation.draft.text = text;
      expect(conversation.canSend, isFalse);
      await conversation.send();
      expect(conversation.draft.text, text);
      expect(conversation.sending, isFalse);
      expect(conversation.interrupted, isFalse);
      expect(conversation.failure, isNull);
      expect(conversation.box.items, isEmpty);
      expect(link().closed, isFalse);
      await reconnect();
      expect([...sent<SendTurn>(), ...sent<SteerTurn>()], isEmpty);
      conversation.draft.text = '短';
      conversation.send();
      await settle();
      expect([...sent<SendTurn>(), ...sent<SteerTurn>()], hasLength(1));
    });
  }

  test('电脑不确定插话有没有送达时保留输入，交给用户决定', () async {
    await open(running: 't1');
    conversation.draft.text = '再快点';
    conversation.send();
    await settle();
    await fail<SteerTurn>('SteerUnconfirmed');
    expect(conversation.draft.text, '再快点');
    expect(conversation.failure!.unconfirmed, isTrue);
    await reconnect();
    expect(sent<SteerTurn>(), hasLength(1));
  });

  test('发送途中断线时保留输入，重连后用同一个请求 ID 核对', () async {
    await open();
    conversation.draft.text = '你好';
    conversation.send();
    await settle();
    await reconnect();
    final [first, second] = sent<SendTurn>().toList();
    expect(second.requestId, first.requestId);
    expect(conversation.draft.text, '你好');
    link().reply<SendTurn>(turn('t', ExecutionStatus.running));
    await settle();
    expect(conversation.draft.text, isEmpty);
    await reconnect();
    expect(sent<SendTurn>(), hasLength(2));
  });

  test('断线期间保留消息流和输入，断线时不能发送也不丢内容', () async {
    await open();
    conversation.draft.text = '你好';
    client.close();
    await conversation.send();
    expect(conversation.draft.text, '你好');
    expect(conversation.interrupted, isTrue);
    expect(conversation.timeline!.rows, hasLength(1));
  });

  test('重取快照时整体替换', () async {
    await open(running: 't1');
    await receive(delta(2, 'a', '新'));
    await receive(const SnapshotRequired(sessionId: 's', seq: 9));
    link().reply<GetSnapshot>(snapshot(9, [agent('b', '只剩这条')]));
    await settle();
    expect(conversation.timeline!.rows.single.id, 'b');
    expect(conversation.running, isFalse);
  });

  group('往前翻页', () {
    GetSnapshot asked() => link().request<GetSnapshot>().command as GetSnapshot;
    List<String> ids() => [for (final row in conversation.timeline!.rows) row.id];

    Future<void> openPaged() async {
      await open();
      await receive(const SnapshotRequired(sessionId: 's', seq: 5));
      link().reply<GetSnapshot>(snapshot(5, [user('u9', '最近')], before: 'u9'));
      await settle();
      link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 5));
      await settle();
      conversation.loadOlder();
      await settle();
    }

    test('首屏从运行中的步骤开始，自动补到这段开头，不接着补上一段', () async {
      await open(running: 't', before: 'empty', items: [agent('empty', ''), command('c3', 'ls')]);
      expect((asked().limit, asked().before), (200, 'empty'));
      conversation.loadOlder(limit: 200);
      expect(sent<GetSnapshot>(), hasLength(2));
      link().reply<GetSnapshot>(snapshot(1, [command('c2', 'pwd')], before: 'c2'));
      await settle();
      expect(asked().before, 'c2');
      await receive(added(2, command('c4', 'date')));
      link().reply<GetSnapshot>(
        snapshot(1, [command('old', 'pwd'), agent('a', '然后'), command('c1', 'ls')], before: 'old'),
      );
      await settle();
      expect(sent<GetSnapshot>(), hasLength(3));
      expect(conversation.older, OlderPage.idle);
      expect(ids(), ['old', 'a', 'c3']);
      expect(conversation.timeline!.rows.last.entries, hasLength(4));
    });

    test('翻页遇到段中时自动补取，失败等手动重试，断线重连接着补', () async {
      await open(before: 'a');
      conversation.loadOlder();
      await settle();
      link().reply<GetSnapshot>(snapshot(1, [command('c2', 'pwd')], before: 'c2'));
      await settle();
      expect(asked().before, 'c2');
      await fail<GetSnapshot>('InternalError');
      conversation.loadOlder();
      await receive(added(2, user('u', '继续')));
      expect(conversation.older, OlderPage.failed);
      expect(sent<GetSnapshot>(), hasLength(3));
      conversation.loadOlder(retry: true);
      await settle();
      await reconnect();
      expect(asked().before, 'c2');
      link().reply<GetSnapshot>(snapshot(1, [command('c1', 'ls')]));
      await settle();
      expect(conversation.timeline!.rows.first.entries, hasLength(2));
      expect(conversation.older, OlderPage.idle);
    });

    test('只取一条的弹层不补步骤', () async {
      await open(limit: 1, before: 'c', items: [command('c', 'ls')]);
      expect(sent<GetSnapshot>(), hasLength(1));
    });

    test('带上位置和条数，同一时间只取一页，期间的新事件照常处理，到开头后不再取', () async {
      await openPaged();
      expect((asked().limit, asked().before), (DaemonClient.pageSize, 'u9'));
      conversation.loadOlder();
      await settle();
      final count = sent<GetSnapshot>().length;
      await receive(added(6, user('u10', '新来的')));
      link().reply<GetSnapshot>(snapshot(5, [user('u1', '更早')]));
      await settle();
      expect(sent<GetSnapshot>(), hasLength(count));
      expect(ids(), ['u1', 'u9', 'u10']);
      expect(conversation.older, OlderPage.idle);
      conversation.loadOlder(retry: true);
      await settle();
      expect(sent<GetSnapshot>(), hasLength(count));
    });

    test('失败后不自动再取，点重试才取', () async {
      await openPaged();
      await fail<GetSnapshot>('InternalError');
      expect(conversation.older, OlderPage.failed);
      final count = sent<GetSnapshot>().length;
      conversation.loadOlder();
      await settle();
      expect(sent<GetSnapshot>(), hasLength(count));
      conversation.loadOlder(retry: true);
      await settle();
      link().reply<GetSnapshot>(snapshot(5, [user('u1', '更早')]));
      await settle();
      expect(ids(), ['u1', 'u9']);
    });

    test('途中断线时重连后接着取，不丢已有的内容', () async {
      await openPaged();
      await reconnect();
      expect(conversation.older, OlderPage.loading);
      expect(asked().before, 'u9');
      expect((link().request<Subscribe>().command as Subscribe).cursor, 5);
      link().reply<GetSnapshot>(snapshot(5, [user('u1', '更早')]));
      await settle();
      expect(ids(), ['u1', 'u9']);
    });

    test('途中重取了首屏时，迟到的一页作废，不影响新的翻页', () async {
      await openPaged();
      final stale = link().request<GetSnapshot>().requestId;
      await receive(const SnapshotRequired(sessionId: 's', seq: 900));
      expect((asked().limit, asked().before), (DaemonClient.pageSize, null));
      link().reply<GetSnapshot>(snapshot(900, [user('u90', '更新的')], before: 'u90'));
      await settle();
      conversation.loadOlder();
      await settle();
      link().receive(Response(requestId: stale, result: snapshot(5, [user('u1', '更早')])));
      await settle();
      expect(ids(), ['u90']);
      expect(conversation.older, OlderPage.loading);
      link().reply<GetSnapshot>(snapshot(900, [user('u80', '中间')], before: 'u80'));
      await settle();
      expect(ids(), ['u80', 'u90']);
    });

    test('途中离开又回来时，迟到的一页作废', () async {
      await openPaged();
      final stale = link().request<GetSnapshot>().requestId;
      conversation.close();
      conversation.open();
      await settle();
      link().reply<GetSnapshot>(snapshot(5, [user('u9', '最近')], before: 'u9'));
      await settle();
      link().receive(Response(requestId: stale, result: snapshot(5, [user('u1', '更早')])));
      await settle();
      expect(ids(), ['u9']);
      expect(conversation.older, OlderPage.idle);
    });
  });

  group('跳过问题', () {
    const host = Welcome(
      versions: protocolVersions,
      version: 4,
      features: PeerFeatures(questionBatches: true, questionSkipping: true, snapshotPaging: true),
    );
    const question = QuestionItem(
      id: 'native',
      turnId: 't1',
      parentItemId: 'tool',
      status: RequestStatus.pending,
      prompt: '怎么选？',
      options: [],
      multiSelect: false,
      allowFreeText: true,
      secret: false,
      canSkip: true,
    );

    test('插话只带看到的普通问题，待后台更新才清掉待办', () async {
      await open(running: 't1', items: [question], host: host);
      conversation.draft.text = '都不选';
      conversation.send();
      await settle();
      final command = link().request<SteerTurn>().command as SteerTurn;
      expect(command.skipQuestions, ['native']);
      expect(command.text, '都不选');
      expect(sent<SkipQuestion>(), isEmpty);
      expect(conversation.timeline!.waitingIds, ['native']);
      link().reply<SteerTurn>(const Ok());
      await receive(updated(2, QuestionItem.fromJson({...question.toJson(), 'status': 'expired', 'skipped': true})));
      expect(conversation.timeline!.waitingIds, isEmpty);
      expect((conversation.timeline!.item('native') as QuestionItem).skipped, isTrue);
    });

    test('点跳过按原请求核对，不发送输入框的草稿和推荐项', () async {
      await open(items: [batch('q')], host: host);
      conversation.draft.text = '还在写';
      final result = conversation.skipQuestion('q');
      await settle();
      expect(link().request<SkipQuestion>().command.toJson(), {
        'type': 'SkipQuestion',
        'sessionId': 's',
        'questionId': 'q',
      });
      await reconnect(host);
      final requests = sent<SkipQuestion>().toList();
      expect(requests, hasLength(2));
      expect(requests.first.requestId, requests.last.requestId);
      expect(await result, isFalse);
      link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 2));
      link().reply<SkipQuestion>(const Ok());
      await settle();
      await receive(updated(2, batch('q', status: QuestionBatchItemStatus.skipped)));
      expect(conversation.timeline!.waitingIds, isEmpty);
      expect(conversation.draft.text, '还在写');
      expect(sent<SendTurn>(), isEmpty);
    });

    test('旧电脑不发送跳过命令，原有消息仍可发送', () async {
      await open(running: 't1', items: [question]);
      expect(conversation.supportsSkipping, isFalse);
      expect(await conversation.skipQuestion(question.id), isFalse);
      expect(sent<SkipQuestion>(), isEmpty);
      conversation.draft.text = '继续';
      conversation.send();
      await settle();
      expect((link().request<SteerTurn>().command as SteerTurn).skipQuestions, isNull);
    });
  });

  group('提问卡', () {
    final item = batch('q');
    final answered = batch(
      'q',
      status: QuestionBatchItemStatus.answered,
      results: const [
        BatchResult(option: 1),
        BatchResult(text: '财务'),
      ],
    );
    const json = {
      'itemId': 'q',
      'results': [
        {'option': 1},
        {'text': '财务'},
      ],
    };

    void pickAll() {
      conversation.pick(item, 0, (_) => const BatchPick(choice: 1));
      conversation.pick(item, 1, (_) => const BatchPick(choice: BatchPick.own, text: '财务'));
    }

    Map<String, Object?>? picks() => conversation.batch.value?.answers.toJson();

    test('回答和输入框里的话一起发出，确认后两边都清空', () async {
      await open(items: [item]);
      pickAll();
      conversation.draft.text = '先做简单的';
      conversation.send();
      await settle();
      expect(link().request<SendTurn>().command.toJson(), {
        'type': 'SendTurn',
        'sessionId': 's',
        'text': '先做简单的',
        'answers': json,
      });
      link().reply<SendTurn>(turn('t2', ExecutionStatus.running));
      await receive(updated(2, answered));
      expect(conversation.draft.text, isEmpty);
      expect(conversation.batch.value, isNull);
      expect(conversation.canSend, isFalse);
    });

    test('没写话时只发回答，一题没答时按普通消息发送', () async {
      await open(items: [item]);
      expect(conversation.canSend, isFalse);
      conversation.pick(item, 0, (_) => const BatchPick(choice: BatchPick.own, text: ' '));
      expect(conversation.canSend, isFalse);
      conversation.draft.text = '换个方向';
      conversation.send();
      await settle();
      expect((link().request<SendTurn>().command as SendTurn).answers, isNull);
      await fail<SendTurn>('TurnBusy');
      conversation.draft.clear();
      pickAll();
      conversation.send();
      await settle();
      expect(link().request<SendTurn>().command.toJson(), containsPair('text', ''));
      expect((link().request<SendTurn>().command as SendTurn).answers!.toJson(), json);
    });

    test('进行中插话作答，这一轮刚好结束时带着回答开始新一轮', () async {
      await open(running: 't1', items: [item]);
      pickAll();
      conversation.send();
      await settle();
      expect(link().request<SteerTurn>().command.toJson(), {
        'type': 'SteerTurn',
        'sessionId': 's',
        'turnId': 't1',
        'text': '',
        'answers': json,
      });
      await fail<SteerTurn>('TurnNotActive');
      await receive(ended(2, 't1'));
      expect((link().request<SendTurn>().command as SendTurn).answers!.toJson(), json);
    });

    for (final code in ['InternalError', 'SteerUnconfirmed', 'NotPending']) {
      test('插话返回 $code 时回答和话都还在，可以再发', () async {
        await open(running: 't1', items: [item]);
        pickAll();
        conversation.draft.text = '另外写的';
        conversation.send();
        await settle();
        await fail<SteerTurn>(code);
        expect(picks(), json);
        expect(conversation.draft.text, '另外写的');
        expect(conversation.canSend, isTrue);
        expect(conversation.batchLocked, isFalse);
      });
    }

    test('在别处答完后清掉已选的，另写的话留着', () async {
      await open(items: [item]);
      pickAll();
      conversation.draft.text = '另外写的';
      await receive(updated(2, answered));
      expect(conversation.batch.value, isNull);
      expect(conversation.draft.text, '另外写的');
    });

    test('发送途中断线后用同一个请求 ID 带着回答核对', () async {
      await open(items: [item]);
      pickAll();
      conversation.send();
      await settle();
      await reconnect();
      final [first, second] = sent<SendTurn>().toList();
      expect(second.requestId, first.requestId);
      expect(second.command.toJson(), first.command.toJson());
      expect(picks(), json);
    });

    test('Agent 没收到、卡片恢复等待时，把交上去的回答填回来，可以再发', () async {
      await open(items: [item]);
      pickAll();
      conversation.send();
      await settle();
      link().reply<SendTurn>(turn('t2', ExecutionStatus.running));
      await receive(updated(2, answered));
      await receive(updated(3, item));
      expect(picks(), json);
      expect(conversation.batchLocked, isFalse);
    });

    test('重新打开时还在等就保留已选的，已处理就清掉', () async {
      await open(items: [item]);
      pickAll();
      for (final (now, kept) in [(item, json), (answered, null)]) {
        conversation.close();
        conversation.open();
        await settle();
        link().reply<GetSnapshot>(snapshot(5, [now]));
        await settle();
        expect(picks(), kept);
      }
    });

    test('电脑不支持时只发文字，不带回答；断线后换成旧版也不补发回答', () async {
      await open(items: [item]);
      pickAll();
      conversation.send();
      await settle();
      await reconnect(oldWelcome);
      expect(sent<SendTurn>(), hasLength(1));
      expect((conversation.failure!.error! as CommandError).code, 'PeerUnsupported');
      expect(picks(), json);
      expect(conversation.canSend, isFalse);
      conversation.draft.text = '直接说';
      conversation.send();
      await settle();
      expect((link().request<SendTurn>().command as SendTurn).answers, isNull);
    });
  });

  group('选了模型', () {
    final session = Session(
      id: 's',
      projectId: 'p',
      runtimeId: 'r',
      kind: SessionKind.main,
      readOnly: false,
      canDelegate: true,
      config: const SessionConfig(modelId: 'old'),
    );
    const picked = SessionConfig(modelId: 'new');

    test('没发送就离开，回来恢复原样，写的话还在', () async {
      await open();
      conversation.configure(session, picked);
      conversation.draft.text = '还没发';
      // 从“需要你”的弹层打开又关上，会话页还开着，不算离开。
      conversation.open(limit: 1);
      conversation.close();
      expect(conversation.configOf(session), picked);
      // Domo 主对话还在显示它的待办，也算离开。
      conversation.open(limit: 1);
      conversation.close(page: true);
      expect(conversation.configOf(session), session.config);
      conversation.close();
      expect(conversation.draft.text, '还没发');
      expect(sent<SendTurn>(), isEmpty);
    });

    test('发出后马上离开，改成新一轮时仍用提交时选的', () async {
      await open(running: 't1');
      conversation.configure(session, picked);
      conversation.draft.text = '再快点';
      conversation.send();
      await settle();
      conversation.close();
      await fail<SteerTurn>('TurnNotActive');
      await receive(ended(2, 't1'));
      expect((link().request<SendTurn>().command as SendTurn).config, picked);
    });
  });

  test('离开对话后继续按顺序发，响应先到时等新一轮，重复推进也只发一条', () async {
    await open(running: 'a');
    for (final text in ['一', '二', '三']) {
      conversation.draft.text = text;
      await conversation.send(queue: true);
    }
    conversation.close();
    await receive(ended(2, 'a'));
    conversation.pump();
    conversation.pump();
    expect(sent<SendTurn>(), hasLength(1));
    link().reply<SendTurn>(turn('b', ExecutionStatus.running));
    await settle();
    expect(sent<SendTurn>(), hasLength(1));
    await receive(started(3, 'b'));
    await receive(ended(4, 'b'));
    await receive(started(5, 'c'));
    await receive(ended(6, 'c'));
    expect(sent<SendTurn>(), hasLength(2));
    link().reply<SendTurn>(turn('c', ExecutionStatus.running));
    await settle();
    expect(sent<SendTurn>().map((r) => (r.command as SendTurn).text), ['一', '二', '三']);
    link().reply<SendTurn>(turn('d', ExecutionStatus.running));
    await settle();
    expect(conversation.box.items, isEmpty);
    expect(conversation.live, isFalse);
  });

  for (final status in [EndStatus.failed, EndStatus.cancelled]) {
    test('上一轮 $status 时暂停，继续后只发一条', () async {
      await open(running: 'a');
      conversation.draft.text = '/compact now';
      await conversation.send();
      await receive(ended(2, 'a', status: status));
      expect(sent<SteerTurn>(), isEmpty);
      expect(sent<SendTurn>(), isEmpty);
      expect(conversation.box.paused, isTrue);
      conversation.pump(resume: true);
      conversation.pump(resume: true);
      expect(sent<SendTurn>(), hasLength(1));
    });
  }

  test('后来的提问卡先处理，回答排到前面，原来的消息不跳过新卡片', () async {
    await open(running: 'a');
    conversation.draft.text = '先排队';
    await conversation.send(queue: true);
    final question = batch('q');
    await receive(added(2, question));
    conversation.pick(question, 0, (_) => const BatchPick(choice: 1));
    await conversation.send(queue: true);
    await receive(ended(3, 'a'));
    expect((sent<SendTurn>().single.command as SendTurn).answers!.itemId, 'q');
    link().reply<SendTurn>(turn('b', ExecutionStatus.running));
    await receive(started(4, 'b'));
    await receive(ended(5, 'b'));
    expect(sent<SendTurn>(), hasLength(1));
    await receive(updated(6, batch('q', status: QuestionBatchItemStatus.answered)));
    expect((sent<SendTurn>().last.command as SendTurn).text, '先排队');
  });

  test('重连补推之前不根据断线前的结束状态发送，补齐后只确认一次', () async {
    await open(running: 'a');
    conversation.draft.text = '排队';
    await conversation.send(queue: true);
    final id = conversation.box.items.single.id;
    await reconnect();
    link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 3));
    await receive(ended(2, 'a'));
    expect(sent<SendTurn>(), isEmpty);
    await receive(started(3, 'b'));
    expect(sent<SendTurn>(), isEmpty);
    await receive(ended(4, 'b'));
    expect(sent<SendTurn>().single.requestId, id);
    await reconnect();
    link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 4));
    await settle();
    expect(sent<SendTurn>().map((request) => request.requestId), [id, id]);
    link().reply<SendTurn>(turn('c', ExecutionStatus.running));
    await receive(started(5, 'c'));
    await receive(ended(6, 'c'));
    expect(conversation.box.items, isEmpty);
    expect(sent<SendTurn>(), hasLength(2));
  });

  test('插话核对不明时保留新草稿，暂停其余消息', () async {
    await open(running: 'a');
    conversation.draft.text = '先排队';
    await conversation.send(queue: true);
    conversation.draft.text = '插话';
    conversation.send();
    await settle();
    conversation.draft.text = '另写的';
    await fail<SteerTurn>('SteerUnconfirmed');
    await receive(ended(2, 'a'));
    expect(conversation.draft.text, '插话\n另写的');
    expect(conversation.failure!.unconfirmed, isTrue);
    expect(conversation.box.items.single.text, '先排队');
    expect(conversation.box.paused, isTrue);
    expect(sent<SendTurn>(), isEmpty);
  });

  test('停止当前这一轮，结束前不重复发', () async {
    await open(running: 't1');
    conversation.stop();
    conversation.stop();
    await settle();
    expect((sent<CancelTurn>().single.command as CancelTurn).turnId, 't1');
    expect(conversation.stopping, isTrue);
    link().reply<CancelTurn>(const Ok());
    await receive(ended(2, 't1', status: EndStatus.cancelled));
    expect(conversation.running, isFalse);
    expect(conversation.stopping, isFalse);
  });

  test('取消委派只发一次，失败可以重试，受理后等条目更新', () async {
    const host = Welcome(
      versions: protocolVersions,
      version: 4,
      features: PeerFeatures(snapshotPaging: true, sessionCollaboration: true),
    );
    await open(items: [delegation()], host: host);
    final task = delegation().delegation;
    Delegation current() => conversation.timeline!.delegation('d')!.delegation;
    void cancel() => conversation.cancelDelegation(current()).ignore();

    cancel();
    cancel();
    final command = sent<CancelDelegation>().single.command as CancelDelegation;
    expect((command.sessionId, command.delegationId), ('s', task.id));
    await fail<CancelDelegation>('CancelFailed');
    expect(conversation.cancellation(current())!.failure, isNotNull);

    cancel();
    link().reply<CancelDelegation>(const Ok());
    await settle();
    cancel();
    expect(sent<CancelDelegation>(), hasLength(2));

    // 换了一版条目，但还在等那台电脑确认。
    await receive(updated(2, delegation(state: 'unknown', revision: 2, cancelPending: true)));
    cancel();
    await receive(updated(3, delegation(state: 'cancelled', revision: 3)));
    cancel();
    expect(sent<CancelDelegation>(), hasLength(2));
  });

  test('没协商会话协作时不发取消委派', () async {
    await open(items: [delegation()]);
    await conversation.cancelDelegation(conversation.timeline!.delegation('d')!.delegation);
    expect(sent<CancelDelegation>(), isEmpty);
  });
}
