import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/timeline.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

void main() {
  String text(Timeline timeline, String id) => (timeline.item(id)! as AgentMessageItem).text;

  test('增量接到条目末尾，同一序号只算一次', () {
    final timeline = Timeline(snapshot(5, [agent('a', '你')]));
    timeline.apply(delta(6, 'a', '好'));
    timeline.apply(delta(6, 'a', '好'));
    timeline.apply(delta(5, 'a', '旧'));
    timeline.apply(delta(7, 'a', '。'));
    expect(text(timeline, 'a'), '你好。');
  });

  test('增量只通知所在的条目，不算行的变化', () {
    final timeline = Timeline(snapshot(0, [agent('a', '一'), agent('b', '二')]));
    final rows = timeline.rows;
    final notified = <String>[];
    for (final entry in rows.expand((row) => row.entries)) {
      entry.addListener(() => notified.add(entry.value.id));
    }
    expect(timeline.apply(delta(1, 'b', '三')), isFalse);
    expect(notified, ['b']);
    expect(timeline.rows, same(rows));
  });

  test('还没有文字的回复不占行，收到第一段文字后出现', () {
    final timeline = Timeline(snapshot(0, const []));
    timeline.apply(added(1, agent('a', '')));
    expect(timeline.rows, isEmpty);
    expect(timeline.apply(delta(2, 'a', '好')), isTrue);
    expect(timeline.rows.single.id, 'a');
  });

  test('增量的目标或字段不对时跳过，后面的照常处理', () {
    final timeline = Timeline(snapshot(0, [agent('a', '一')]));
    timeline.apply(delta(1, '陌生条目', '二'));
    timeline.apply(delta(2, 'a', '三', field: ItemDeltaField.output));
    timeline.apply(const UnknownEvent(sessionId: 's', seq: 3, originalType: 'FromTheFuture'));
    timeline.apply(delta(4, 'a', '四'));
    expect(text(timeline, 'a'), '一四');
  });

  test('各子 Agent 原位更新，完成后保留独立行和启动顺序', () {
    SubagentItem child(String id, {String turn = 't', ItemStatus status = ItemStatus.completed}) =>
        SubagentItem(id: id, turnId: turn, status: status, childSessionId: 'child-$id', task: id);
    final timeline = Timeline(
      snapshot(0, [
        child('a'),
        child('b', status: ItemStatus.running),
        child('c'),
        child('d', turn: 'next'),
        child('e', turn: 'next'),
        command('edit', 'ls'),
        child('f'),
        child('g', status: ItemStatus.failed),
      ]),
    );
    final rows = timeline.rows;
    expect(rows, hasLength(8));
    expect(timeline.apply(ItemUpdated(sessionId: 's', seq: 1, item: child('b'))), isFalse);
    expect(timeline.rows, same(rows));
    expect(rows.map((row) => row.entries.single.value.id), ['a', 'b', 'c', 'd', 'e', 'edit', 'f', 'g']);
    expect((rows[1].entries.single.value as SubagentItem).status, ItemStatus.completed);
  });

  test('连续的思考和工具调用合成一行，被回复隔开的分成两行', () {
    final timeline = Timeline(
      snapshot(0, [
        user('u', '看看'),
        const ReasoningItem(id: 'r1', turnId: 't', status: ItemStatus.completed, text: '想'),
        command('c1', 'ls'),
        command('c2', 'pwd'),
        agent('a', '好'),
        command('c3', 'date'),
      ]),
    );
    expect(timeline.rows.map((row) => row.entries.length), [1, 3, 1, 1]);
  });

  test('末尾的步骤在两步之间仍算没做完，开始回复或这一轮结束后不算', () {
    final timeline = Timeline(snapshot(0, [user('u', '看看'), command('c1', 'ls')], running: 't'));
    expect(timeline.liveSteps, 'c1');
    expect(timeline.activeItem, isNull);
    timeline.apply(added(1, command('c2', 'pwd', status: ItemStatus.running)));
    expect(timeline.liveSteps, 'c1');
    expect(timeline.activeItem?.id, 'c2');
    timeline.apply(added(2, agent('a', '好')));
    expect(timeline.liveSteps, isNull);
    timeline.apply(added(3, command('c3', 'date')));
    expect(timeline.liveSteps, 'c3');
    timeline.apply(ended(4, 't'));
    expect(timeline.liveSteps, isNull);
  });

  test('轮次开始和结束，以及快照里的轮次状态', () {
    final timeline = Timeline(snapshot(1, const [], running: 't1'));
    expect(timeline.activeTurnId, 't1');
    expect(timeline.apply(ended(2, 't1', status: EndStatus.cancelled)), isTrue);
    expect(timeline.activeTurnId, isNull);
    expect(timeline.lastEnd!.status, EndStatus.cancelled);
    timeline.apply(started(3, 't2'));
    expect(timeline.activeTurnId, 't2');
  });

  test('快照、翻页、重连和实时结束都按整轮真实起止时间计算耗时', () {
    Turn timed(String id, ExecutionStatus status, int start, [int? end]) =>
        Turn.fromJson({...turn(id, status).toJson(), 'startedAt': start, 'endedAt': ?end});
    Snapshot page(Turn value) => Snapshot(sessionId: 's', cursor: 1, entities: [value], items: const []);
    final timeline = Timeline(page(timed('t', ExecutionStatus.running, 2000)));
    expect(timeline.elapsed('t'), isNull);
    timeline.apply(const TurnEnded(sessionId: 's', seq: 2, turnId: 't', status: EndStatus.completed, endedAt: 5000));
    timeline.prepend(page(timed('t', ExecutionStatus.running, 2000)));
    expect(timeline.elapsed('t'), const Duration(seconds: 3));
    timeline.prepend(page(timed('old', ExecutionStatus.completed, 100, 1800)));
    expect(timeline.elapsed('old'), const Duration(milliseconds: 1700));
    timeline.apply(TurnStarted(sessionId: 's', seq: 3, turn: timed('next', ExecutionStatus.running, 5100)));
    timeline.refresh(Timeline(page(timed('next', ExecutionStatus.completed, 5100, 6500))));
    expect(timeline.elapsed('next'), const Duration(milliseconds: 1400));
    expect(timeline.elapsed('old'), const Duration(milliseconds: 1700));
    expect(Timeline(page(timed('t', ExecutionStatus.cancelled, 6000))).elapsed('t'), isNull);
    expect(Timeline(page(timed('t', ExecutionStatus.failed, 6000, 5000))).elapsed('t'), isNull);
  });

  test('费用来自当前运行，随最新一轮移动，切换运行和翻页不带入旧金额', () {
    UsageUpdated usage(String runId, int seq, num? usd) =>
        UsageUpdated(sessionId: 's', seq: seq, runId: runId, inputTokens: 9, outputTokens: 4, costUsd: usd);
    Snapshot page(String id, UsageUpdated report) => Snapshot(
      sessionId: 's',
      cursor: report.seq,
      entities: [turn(id, ExecutionStatus.completed)],
      items: const [],
      usage: report,
    );
    final timeline = Timeline(page('first', usage('r', 2, 1.46)));
    expect(timeline.costOf('first'), 1.46);
    timeline.prepend(page('old', usage('r', 1, 0.37)));
    expect(timeline.costOf('old'), isNull);
    expect(timeline.costOf('first'), 1.46);
    timeline.apply(started(3, 'next'));
    expect(timeline.costOf('first'), isNull);
    expect(timeline.costOf('next'), 1.46);
    timeline.apply(usage('r', 4, null));
    expect(timeline.costOf('next'), 1.46);
    timeline.apply(usage('old-run', 5, 900));
    expect(timeline.costOf('next'), 1.46);
    timeline.apply(ended(6, 'next'));
    expect(timeline.apply(usage('r', 7, 1.63)), isTrue);
    expect(timeline.costOf('next'), 1.63);
    timeline.apply(
      TurnStarted(
        sessionId: 's',
        seq: 8,
        turn: Turn.fromJson({...turn('last', ExecutionStatus.running).toJson(), 'runId': 'other'}),
      ),
    );
    expect(timeline.costOf('last'), isNull);
    timeline.apply(usage('other', 9, 0));
    expect(timeline.costOf('last'), 0);
    timeline.refresh(Timeline(page('restored', usage('old-run', 10, 5))));
    expect(timeline.costOf('restored'), isNull);
  });

  test('只有确认是开轮消息才用轮次时间，缺少时间的插话不显示', () {
    final first = user('first', '旧消息');
    final second = user('second', '插话');
    final timed = UserMessageItem.fromJson({...user('third', '补充').toJson(), 'startedAt': 3100});
    final timeline = Timeline(
      Snapshot(
        sessionId: 's',
        cursor: 0,
        before: 'second',
        entities: [
          Turn.fromJson({...turn('t', ExecutionStatus.completed).toJson(), 'startedAt': 2000}),
        ],
        items: [second, timed],
      ),
    );
    expect(timeline.sentAt(second), isNull);
    expect(timeline.sentAt(timed), 3100);
    timeline.prepend(snapshot(0, [first]));
    expect(timeline.sentAt(first), 2000);
    expect(timeline.sentAt(second), isNull);
  });

  test('内容和活动摘要是不是同一步，按最近一轮的状态和起止时间对', () {
    ActivitySummary summary(ExecutionStatus status, int at) =>
        ActivitySummary(sessionId: 's', status: status, waitingCount: 0, updatedAt: at);
    final timeline = Timeline(
      Snapshot(
        sessionId: 's',
        cursor: 1,
        entities: [
          Session.fromJson({
            'type': 'Session',
            'id': 's',
            'projectId': 'p',
            'runtimeId': 'r',
            'kind': 'main',
            'readOnly': false,
            'canDelegate': true,
            'updatedAt': 5,
            'config': <String, Object?>{},
          }),
          turn('t1', ExecutionStatus.completed),
        ],
        items: const [],
      ),
    );
    expect(timeline.matches(summary(ExecutionStatus.completed, 5)), isTrue);
    // 摘要已经说到下一轮结束，内容还没到。
    final next = summary(ExecutionStatus.completed, 9);
    expect(timeline.matches(next), isFalse);
    timeline.apply(started(2, 't2'));
    expect(timeline.matches(next), isFalse);
    timeline.apply(ended(3, 't2', at: 9));
    expect(timeline.matches(next), isTrue);
    // 电脑中途退出的一轮没有结束时间，摘要的时间也不变，只有状态不同。
    timeline
      ..apply(started(4, 't3'))
      ..apply(ended(5, 't3', status: EndStatus.failed));
    expect(timeline.matches(next), isFalse);
    expect(timeline.matches(summary(ExecutionStatus.failed, 9)), isTrue);
  });

  test('只有新内容手里都有时，才跟着更新到摘要说的那一步', () {
    Timeline at(String turnId, int updatedAt, List<SessionItem> items, {List<String>? truncated}) => Timeline(
      Snapshot(
        sessionId: 's',
        cursor: 1,
        entities: [
          session('s', updatedAt: updatedAt),
          turn(turnId, ExecutionStatus.completed),
        ],
        items: items,
        truncatedItems: truncated,
      ),
    );
    final next = activity('s', status: ExecutionStatus.completed, updatedAt: 9);
    final held = at('t1', 5, [agent('a', '旧回复'), agent('b', '写了一半')]);
    // 弹层只取一条，中间隔着没见过的。
    held.refresh(at('t2', 9, [agent('d', '更新的回复')]));
    expect(held.matches(next), isFalse);
    held.refresh(at('t2', 9, [agent('b', '…')], truncated: ['b']));
    expect(held.matches(next), isFalse);
    held.refresh(at('t2', 9, [agent('b', '写完了')]));
    expect(held.matches(next), isTrue);
    expect((held.item('b')! as AgentMessageItem).text, '写完了');
  });

  group('派出的对话里谁写的', () {
    Snapshot page(Map<String, Object?> session, {String? before}) => Snapshot.fromJson({
      ...snapshot(0, [user('a', '第一句'), agent('b', '好'), user('c', '后一句', turnId: 'n')], before: before).toJson(),
      'entities': [
        {
          'type': 'Session',
          'id': 's',
          'projectId': 'p',
          'runtimeId': 'r',
          'kind': 'main',
          'readOnly': false,
          'canDelegate': true,
          'config': {'permissionMode': 'auto', 'planMode': false},
          ...session,
        },
      ],
    });
    List<String?> writers(Timeline timeline) => [
      for (final id in ['a', 'c']) timeline.assignerOf(timeline.item(id)! as UserMessageItem)?.sessionId,
    ];
    const delegated = {
      'delegatedFrom': {'sessionId': 'main', 'delegationId': 'd'},
    };

    test('委派的任务只有第一句是，还没翻到开头时不认', () {
      expect(writers(Timeline(page(delegated))), ['main', null]);
      expect(writers(Timeline(page(delegated, before: 'a'))), [null, null]);
      expect(writers(Timeline(page(const {}))), [null, null]);
    });

    test('缓存尾页保留真实起点，不能把本人消息认成委派方', () {
      final full = page(delegated);
      final session = full.entities.single as Session;
      final tail = Timeline(Timeline(full).recent(session, 1));
      expect(tail.assignerOf(tail.item('c')! as UserMessageItem), isNull);
      expect(tail.before, 'c');
      expect(tail.paged, isTrue);
      final partial = Timeline(page(delegated, before: 'a')).recent(session, 50);
      expect(partial.before, 'a');
      expect(writers(Timeline(partial)), [null, null]);
      expect(writers(Timeline(Timeline(full).recent(session, 50))), ['main', null]);
    });

    test('子 Agent 的会话里都是上级写的', () {
      expect(writers(Timeline(page(const {'kind': 'subagent', 'readOnly': true, 'parentSessionId': 'main'}))), [
        'main',
        'main',
      ]);
    });
  });

  group('插件唤醒的一轮里谁写的', () {
    // 快照里的 Turn.text 总是空的。
    Snapshot page(List<SessionItem> items, {String? before}) => Snapshot.fromJson({
      ...snapshot(0, items, before: before).toJson(),
      'entities': [
        {
          ...turn('w', ExecutionStatus.completed).toJson(),
          'origin': {'kind': 'plugin', 'pluginId': 'lead'},
        },
      ],
    });
    final wake = user('wake', '有任务做完了', turnId: 'w');
    final steer = user('steer', '先别急', turnId: 'w');
    test('旧电脑上按实际发言时间排，首条唤醒消息不计入，同轮的用户插话计入', () {
      final first = UserMessageItem.fromJson({...wake.toJson(), 'startedAt': 100});
      final next = UserMessageItem.fromJson({...steer.toJson(), 'startedAt': 200});
      expect(Timeline(page([first])).lastUserMessageAt, isNull);
      expect(Timeline(page([first, next])).lastUserMessageAt, 200);
    });
    List<String?> wakes(Timeline timeline) => [
      for (final row in timeline.rows)
        if (row.entries.single.value case final UserMessageItem item) timeline.wakeOf(item),
    ];

    test('唤醒和插话分在两页时，插话始终是用户写的', () {
      final timeline = Timeline(page([steer, agent('b', '好', turnId: 'w')], before: 'steer'));
      expect(wakes(timeline), [null]);
      expect(timeline.isIncoming(steer), isFalse);
      timeline.prepend(page([user('u', '开头'), wake, agent('a', '看一下', turnId: 'w')]));
      expect(wakes(timeline), [null, 'lead', null]);
    });

    test('唤醒正好是一页的第一条时，接上前一页后认出来', () {
      final timeline = Timeline(page([wake, agent('a', '看一下', turnId: 'w'), steer], before: 'wake'));
      expect(wakes(timeline), [null, null]);
      timeline.prepend(page([user('u', '开头')], before: 'u'));
      expect(wakes(timeline), [null, 'lead', null]);
    });

    test('对话由唤醒开始时，第一条就是', () => expect(wakes(Timeline(page([wake, steer]))), ['lead', null]));
  });

  group('顶栏的计划', () {
    const steps = {'甲': ItemStatus.completed, '乙': ItemStatus.running, '丙': ItemStatus.pending};
    List<ItemStatus> statuses(Timeline timeline) => [
      for (final step in timeline.stepsOf(timeline.item('p')! as PlanItem)) step.status,
    ];

    test('进行中一直显示，全部做完也不收，正常结束才收起', () {
      final timeline = Timeline(snapshot(0, [plan('p', steps)], running: 't'));
      expect(timeline.plan!.id, 'p');
      timeline.apply(updated(1, plan('p', {'甲': ItemStatus.completed}, status: ItemStatus.completed)));
      expect(timeline.plan, isNotNull);
      timeline.apply(ended(2, 't'));
      expect(timeline.plan, isNull);
    });

    test('出错或中断时没做完的留到下一轮开始，正在做的那步改成这一轮的结果', () {
      for (final (end, status) in [
        (EndStatus.failed, ItemStatus.failed),
        (EndStatus.cancelled, ItemStatus.cancelled),
      ]) {
        final timeline = Timeline(snapshot(0, [plan('p', steps)], running: 't'))..apply(ended(1, 't', status: end));
        expect(timeline.plan, isNotNull);
        expect(statuses(timeline), [ItemStatus.completed, status, ItemStatus.pending]);
        timeline.apply(started(2, 't2'));
        expect(timeline.plan, isNull);
        // 消息流里那一张仍是当时的结果。
        expect(statuses(timeline), [ItemStatus.completed, status, ItemStatus.pending]);
      }
    });

    test('出错时已经做完的、Agent 撤掉的、没列步骤的和更早一轮的都不显示', () {
      final done = Timeline(
        snapshot(0, [
          plan('p', {'甲': ItemStatus.completed}),
        ], running: 't'),
      )..apply(ended(1, 't', status: EndStatus.failed));
      expect(done.plan, isNull);
      for (final item in [
        plan('p', steps, status: ItemStatus.cancelled),
        plan('p', const {}),
        plan('p', steps, turnId: 'old'),
      ]) {
        expect(Timeline(snapshot(0, [item], running: 't')).plan, isNull);
      }
    });

    test('在已加载的一段之前、还没做完的也算', () {
      final timeline = Timeline(snapshot(0, [agent('a', '好')], running: 't', before: 'a', outside: [plan('p', steps)]));
      expect(timeline.plan!.id, 'p');
    });
  });

  group('分页', () {
    List<String> ids(Timeline timeline) => [for (final row in timeline.rows) row.id];

    test('更早的一页接在前面，窗口外的条目移到页里的位置，手里的值和轮次不变', () {
      final timeline = Timeline(
        snapshot(5, [user('u9', '最近')], running: 't2', before: 'u9', outside: [agent('a1', '新的')]),
      );
      expect(ids(timeline), ['u9']);
      timeline.prepend(
        Snapshot(
          sessionId: 's',
          cursor: 9,
          entities: [turn('t1', ExecutionStatus.failed)],
          items: [user('u1', '更早'), agent('a1', '页里的'), user('u2', '再后')],
          before: 'u1',
        ),
      );
      expect(ids(timeline), ['u1', 'a1', 'u2', 'u9']);
      expect(text(timeline, 'a1'), '新的');
      expect(timeline.before, 'u1');
      expect((timeline.activeTurnId, timeline.lastEnd), ('t2', null));
      // 页的 cursor 不推进事件位置。
      timeline.apply(delta(6, 'a1', '增量'));
      expect(text(timeline, 'a1'), '新的增量');
      timeline.prepend(snapshot(9, [user('u0', '开头')]));
      expect(ids(timeline).first, 'u0');
      expect(timeline.before, isNull);
    });

    test('手里没有的条目更新时不追加到末尾，陌生条目的增量忽略', () {
      final timeline = Timeline(snapshot(0, [user('u9', '最近')], before: 'u9'));
      timeline.apply(updated(1, agent('old', '改过', status: ItemStatus.completed)));
      timeline.apply(delta(2, 'nobody', '丢掉'));
      expect(ids(timeline), ['u9']);
      timeline.apply(added(3, user('u10', '新来的')));
      timeline.prepend(snapshot(0, [agent('old', '改之前', status: ItemStatus.completed)]));
      expect(ids(timeline), ['old', 'u9', 'u10']);
      expect(text(timeline, 'old'), '改过');
    });

    test('手里截短且已结束的换成页里完整的，没结束的不换', () {
      final timeline = Timeline(
        snapshot(
          0,
          [user('u9', '最近')],
          before: 'u9',
          outside: [
            agent('ended', '尾', status: ItemStatus.completed),
            agent('open', '尾'),
          ],
          truncated: ['ended', 'open'],
        ),
      );
      timeline.prepend(snapshot(0, [agent('ended', '全文尾', status: ItemStatus.completed), agent('open', '全文尾')]));
      expect(text(timeline, 'ended'), '全文尾');
      expect(text(timeline, 'open'), '尾');
    });

    test('窗口外等用户处理的提到末尾并计入等待，处理后回到原位', () {
      final timeline = Timeline(
        snapshot(
          0,
          [user('u9', '最近')],
          running: 't',
          before: 'u9',
          outside: [
            command('tool', 'ls', status: ItemStatus.pending),
            approval('a'),
          ],
        ),
      );
      expect(timeline.waiting, isTrue);
      expect([for (final row in timeline.rows) (row.id, row.earlier)], [('u9', false), ('a', true)]);
      expect(timeline.item('tool'), isA<ToolItem>());
      // 翻到它那一页时仍留在末尾。
      timeline.prepend(snapshot(0, [command('tool', 'ls', status: ItemStatus.pending), approval('a')], before: 'tool'));
      expect(ids(timeline), ['tool', 'u9', 'a']);
      expect(timeline.apply(updated(1, approval('a', pending: false))), isTrue);
      expect(ids(timeline), ['tool', 'a', 'u9']);
      expect(timeline.waiting, isFalse);
      expect(timeline.denied(timeline.item('tool')!), isTrue);
    });

    test('审批在窗口外已拒绝时，窗口里晚到的工具仍算被拒绝', () {
      final tool = command('tool', 'ls', status: ItemStatus.failed);
      final timeline = Timeline(snapshot(0, [tool], before: 'tool', outside: [approval('a', pending: false)]));
      expect(timeline.denied(tool), isTrue);
      // 页里引用的工具已经在这一段里，不再记到窗口外。
      timeline.prepend(snapshot(0, [approval('a', pending: false)], outside: [tool]));
      expect(ids(timeline), ['a', 'tool']);
    });

    test('窗口外的提问卡恢复等待时显示出来', () {
      final timeline = Timeline(snapshot(0, [user('u9', '最近')], before: 'u9'));
      expect(timeline.apply(updated(1, batch('q'))), isTrue);
      expect(timeline.openBatch!.id, 'q');
      expect(ids(timeline), ['u9', 'q']);
    });

    test('跨页的连续步骤合成一行，保留最初的行和条目身份，运行中追加也不变', () {
      final timeline = Timeline(snapshot(0, [command('c3', 'ls'), command('c4', 'ls')], before: 'c3', running: 't'));
      final row = timeline.rows.single;
      timeline.prepend(snapshot(0, [command('c2', 'ls'), agent('empty', '')], before: 'c2'));
      expect(timeline.rows.single.id, row.id);
      timeline.prepend(snapshot(0, [command('c1', 'ls')]));
      timeline.apply(added(1, command('c5', 'ls')));
      final merged = timeline.rows.single;
      expect(merged.id, row.id);
      expect(merged.entries, hasLength(5));
      expect(merged.entries[2], same(row.entries.first));
      expect(merged.entries.map((entry) => entry.value.id), ['c1', 'c2', 'c3', 'c4', 'c5']);
    });

    test('两页交界处的文字回复仍各自成行，页内相邻回复合并', () {
      final timeline = Timeline(snapshot(0, [agent('a2', '继续'), agent('a3', '最后')], before: 'a2'));
      timeline.prepend(snapshot(0, [agent('a1', '开头')]));
      expect(ids(timeline), ['a1', 'a2']);
      expect(timeline.rows.last.entries, hasLength(2));
    });

    test('不同轮次的步骤和被提到末尾的审批隔开的步骤仍分行', () {
      final timeline = Timeline(snapshot(0, [command('c2', 'ls')], before: 'c2', outside: [approval('a')]));
      timeline.prepend(snapshot(0, [approval('a')], before: 'a'));
      expect(timeline.leadingSteps, isNull);
      timeline.prepend(
        snapshot(0, [
          const ReasoningItem(id: 'r', turnId: 'previous', status: ItemStatus.completed, text: '想'),
          command('c1', 'pwd'),
        ]),
      );
      expect(ids(timeline), ['r', 'c1', 'c2', 'a']);
      expect(timeline.rows.last.earlier, isTrue);
    });

    test('审批和它的工具都截短时，两条都收到完整更新才算完整，增量不算', () {
      final timeline = Timeline(
        snapshot(0, [command('tool', '尾', status: ItemStatus.running), approval('a')], truncated: ['tool', 'a']),
      );
      bool incomplete() => timeline.incomplete(timeline.item('a')! as ApprovalItem);
      expect(incomplete(), isTrue);
      timeline.apply(delta(1, 'tool', '更多', field: ItemDeltaField.output));
      expect(incomplete(), isTrue);
      timeline.apply(updated(2, approval('a')));
      expect(incomplete(), isTrue);
      timeline.apply(updated(3, command('tool', '全部', status: ItemStatus.running)));
      expect(incomplete(), isFalse);
    });
  });

  test('同一对话有卡片才隐藏对应的委派步骤，失败、其他工具和未匹配的调用保留', () {
    ToolItem call(String id, String title, {String? key = 'd', ItemStatus status = ItemStatus.completed}) =>
        ToolItem.fromJson({
          ...command(id, title, status: status).toJson(),
          'rawInput': {'delegationId': ?key},
        });
    final timeline = Timeline(
      snapshot(0, [
        command('a', 'ls'),
        call('run', 'tenon / delegate', status: ItemStatus.running),
        call('retry', 'tenon__delegate'),
        call('late', 'mcp__tenon__delegate', key: null),
        call('fail', 'tenon / delegate', status: ItemStatus.failed),
        call('other', 'mcp__other__delegate'),
        call('cancel', 'tenon__cancel'),
        call('missing', 'mcp__tenon__delegate', key: 'other'),
      ]),
    );
    Iterable<String> steps() => timeline.rows.first.entries.map((entry) => entry.value.id);
    expect(steps(), hasLength(8));
    timeline.apply(added(1, delegation(turnId: 'next')));
    expect(steps(), ['a', 'late', 'fail', 'other', 'cancel', 'missing']);
    expect(timeline.apply(updated(2, call('late', 'mcp__tenon__delegate'))), isTrue);
    expect(timeline.apply(updated(3, call('run', 'tenon / delegate', status: ItemStatus.failed))), isTrue);
    expect(steps(), ['a', 'run', 'fail', 'other', 'cancel', 'missing']);
  });

  test('同轮产物只抵消成功发布，失败、其他工具和还没有卡片的调用保留', () {
    final timeline = Timeline(
      snapshot(0, [
        command('one', 'tenon / publish_artifact', status: ItemStatus.running),
        command('fail', 'tenon__publish_artifact', status: ItemStatus.failed),
        command('other', 'mcp__other__publish_artifact'),
      ]),
    );
    const item = ArtifactItem(
      id: 'card',
      turnId: 't',
      artifactId: 'a',
      action: ArtifactItemAction.created,
      version: 1,
      kind: ArtifactKind.html,
      title: '首页',
      entry: 'index.html',
      status: 'completed',
      fileCount: 1,
      totalBytes: 123,
    );
    Iterable<String> ids() => timeline.rows.expand((r) => r.entries).map((e) => e.value.id);
    timeline.apply(added(1, item));
    expect(ids(), ['one', 'fail', 'other', 'card']);
    timeline.apply(updated(2, command('one', 'tenon / publish_artifact')));
    expect(ids(), ['fail', 'other', 'card']);
    timeline.apply(added(3, command('two', 'mcp__tenon__publish_artifact')));
    expect(ids(), ['fail', 'other', 'card', 'two']);
  });

  test('截取末尾时不切开一个字符', () {
    expect(tail('ab🦊', 1), '');
    expect(tail('ab🦊', 2), '🦊');
    expect(tail('ab', 5), 'ab');
  });
}
