import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/needs_you.dart';
import 'package:tenon_mobile/state/timeline.dart';
import 'package:tenon_mobile/ui/needs_you_row.dart';
import 'package:tenon_mobile/ui/request_rows.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

/// 对话 [from] 派出的任务。
Map<String, Object?> _from(String from) => {
  'delegatedFrom': {'sessionId': from, 'delegationId': 'd-$from'},
};

SessionItem _settled(String id) =>
    SessionItem.fromJson({...approval(id).toJson(), 'status': 'answered', 'decision': 'allowOnce'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<FakeDesk> start() {
    useRealNetwork();
    return FakeDesk.start();
  }

  Iterable<C> sent<C extends Command>(FakeDesk desk) => desk.commands.whereType<C>();

  // 点击落在哪里只有界面测得到。
  testWidgets('连点一行时，第二下不会落到弹层的按钮上', (tester) async {
    tester.usePhone();
    final desk = (await tester.runAsync(start))!;
    desk
      ..sessions = [session('s', title: '发布新版')]
      ..activities = [activity('s', status: ExecutionStatus.running, waiting: 1)]
      ..items['s'] = [approval('a')];
    final computers = await tester.pairWith([desk]);
    await tester.pumpWidget(TenonApp(computers));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      await tester.runAsync(desk.host.close);
    });
    await tester.waitFor(() => computers.all.single.sessions != null);
    await tester.tapOn(find.bySemanticsLabel('按状态'));

    final row = find.descendant(of: find.byType(NeedsYouRow), matching: find.text('发布新版'));
    final allow = find.descendant(of: find.byType(RequestCard), matching: find.text('本次允许'));
    await tester.tapOn(row);
    await tester.show(allow);
    await tester.tap(allow, warnIfMissed: false);
    await tester.pump();
    expect(sent<DecideApproval>(desk), isEmpty);
  });

  testWidgets('又来一件时原来的卡片上移，紧接着的点击不算，停稳后才能点', (tester) async {
    tester.usePhone();
    final desk = (await tester.runAsync(start))!;
    desk
      ..coordinator = 'lead'
      ..sessions = [domo('s', title: '管家'), session('job', more: _from('s'))]
      ..activities = [activity('job', status: ExecutionStatus.running, waiting: 1)]
      ..items['s'] = [for (var i = 0; i < 20; i++) user('u$i', '第 $i 件'), agent('hi', '已经派出去了')]
      ..items['job'] = [approval('a')];
    Finder allow(String id) => find.descendant(
      of: find.ancestor(of: find.text('要继续吗 $id'), matching: find.byType(RequestCard)),
      matching: find.text('本次允许'),
    );
    await tester.openChat([desk], allow('a'));
    await tester.waitFor(() => desk.credited.contains('job'));
    await tester.pump(const Duration(milliseconds: 320));
    final before = tester.getCenter(allow('a'));
    desk
      ..items['two'] = [approval('b')]
      ..push(activity('two', waiting: 1))
      ..changeSessions([...desk.sessions, session('two', more: _from('s'))]);
    await tester.show(allow('b'));
    expect(tester.getCenter(allow('a')).dy, lessThan(before.dy));
    // 正要点原来那一件。
    await tester.tapAt(before);
    await tester.tap(allow('b'), warnIfMissed: false);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 20));
    expect(sent<DecideApproval>(desk), isEmpty);
    await tester.tapOn(allow('b'));
    await tester.waitFor(() => sent<DecideApproval>(desk).isNotEmpty);
    expect(sent<DecideApproval>(desk).single.sessionId, 'two');
  });

  test('多层子 Agent 和 Domo 派出的归到所属对话，别处的不算在这一页，审批发给实际会话', () async {
    final desk = await start();
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('lead', title: '管家'),
        session('job', more: _from('lead')),
        session('main'),
        session('kid', parent: 'main'),
        session('deep', parent: 'kid'),
        session('other'),
      ]
      ..activities = [
        for (final id in ['job', 'kid', 'deep', 'other']) activity(id, waiting: 1),
      ]
      ..items['deep'] = [approval('a')];
    final computers = await pairAll([desk]);
    List<String> inside(String id) => [for (final task in needsInside(computers.tasks(), id)) task.session.id];
    Map<String, List<String>> elsewhere(String id) => {
      for (final entry in needsElsewhere(computers.tasks(), id))
        entry.task.session.id: [for (final source in entry.sources) source.session.id],
    };

    expect(inside('main'), unorderedEquals(['kid', 'deep']));
    expect(inside('lead'), ['job']);
    expect(inside('other'), isEmpty);
    expect(elsewhere('main').keys, unorderedEquals(['job', 'other']));
    expect(elsewhere('lead')['main'], unorderedEquals(['kid', 'deep']));
    expect(elsewhere('other').keys, isNot(contains('other')));

    final chat = await openSession(computers, desk, 'deep');
    await chat.respond(
      'a',
      DecideApproval(sessionId: chat.sessionId, approvalId: 'a', decision: ApprovalDecision.deny),
    );
    expect(sent<DecideApproval>(desk).single.sessionId, 'deep');
  });

  test('会话页只为等处理的订阅并各取一条，新来的接在后面，处理完取消订阅；进入时重取整屏', () async {
    final desk = await start();
    desk
      ..coordinator = 'lead'
      ..sessions = [domo('s'), session('job', more: _from('s')), session('two', more: _from('s'))]
      ..activities = [activity('job', status: ExecutionStatus.running, waiting: 1)]
      ..items['job'] = [for (var i = 0; i < 5; i++) user('j$i', '第 $i 条'), approval('a')]
      ..items['two'] = [approval('b')];
    final computers = await pairAll([desk]);
    final needs = InsideNeeds(computers, () => computers.all, 's');
    addTearDown(needs.dispose);
    List<String> ids() => [for (final (task, _) in needs.entries) task.session.id];
    List<int> limits(String id) => [
      for (final item in sent<GetSnapshot>(desk))
        if (item.sessionId == id) item.limit!,
    ];
    await until(() => desk.credited.contains('job'));
    expect(ids(), ['job']);
    expect(limits('job'), [1]);
    expect(limits('two'), isEmpty);

    desk.push(activity('two', waiting: 1));
    await until(() => desk.credited.contains('two'));
    expect(ids(), ['job', 'two']);

    // 卡片还在时进入那个任务，返回后仍跟着。
    final chat = await openSession(computers, desk, 'job');
    await until(() => chat.timeline?.item('j0') != null);
    expect(limits('job'), [1, 50]);
    chat.close(page: true);
    expect(chat.live, isTrue);

    desk.push(activity('job', status: ExecutionStatus.running));
    await until(() => ids().length == 1 && !chat.live);
    expect(ids(), ['two']);

    // 出错的要打开那个对话看，不订阅。
    desk.push(activity('two', status: ExecutionStatus.failed, updatedAt: 9));
    await until(() => needs.entries.single.$2 == null);
    computers.all.single.markSeen(computers.all.single.activityOf('two'));
    await until(() => ids().isEmpty);
  });

  test('弹层只取一条，断线后会话页仍是上次的整屏，卡片是处理后的结果', () async {
    final desk = await start();
    desk
      ..sessions = [session('s')]
      ..items['s'] = [agent('m1', '先跑测试'), approval('a'), agent('m2', '等你确认')];
    final computers = await pairAll([desk]);
    final chat = await openSession(computers, desk);
    chat.close(page: true);
    await until(() => sent<Unsubscribe>(desk).isNotEmpty);

    desk.credited.clear();
    chat.open(limit: 1);
    await until(() => chat.live && desk.credited.contains('s'));
    expect(chat.timeline!.item('m1'), isNull);
    desk.emit(updated(2, _settled('a')));
    await until(() => !isWaiting(chat.timeline!.item('a')!));
    chat.close();

    desk.cut();
    await until(() => !computers.all.single.healthy);
    chat.open(offline: true);
    expect([
      for (final id in ['m1', 'm2']) chat.timeline!.item(id),
    ], everyElement(isNotNull));
    expect(isWaiting(chat.timeline!.item('a')!), isFalse);
  });

  test('只在弹层里取到过新回复时，断线后看到的旧内容和新摘要对不上，不能算看过', () async {
    final desk = await start();
    List<Entity> latest(int at) => [session('s', updatedAt: at), turn('t$at', ExecutionStatus.completed)];
    desk
      ..sessions = [session('s')]
      ..items['s'] = [agent('m1', '先跑测试')]
      ..entities['s'] = latest(5);
    final computers = await pairAll([desk]);
    final computer = computers.all.single;
    final chat = await openSession(computers, desk);
    chat.close(page: true);

    desk
      ..items['s'] = [agent('m1', '先跑测试'), agent('m2', '新的回复'), batch('b')]
      ..entities['s'] = latest(9)
      ..credited.clear()
      ..push(activity('s', status: ExecutionStatus.completed, waiting: 1, updatedAt: 9));
    await until(() => computer.unseen('s'));
    chat.open(limit: 1);
    await until(() => chat.live && desk.credited.contains('s'));
    chat.close();

    desk.cut();
    await until(() => !computer.healthy);
    chat.open(offline: true);
    expect(chat.timeline!.item('m1'), isNotNull);
    expect(chat.timeline!.matches(computer.activityOf('s')!), isFalse);
  });

  test('只在弹层里看过的会话，断线时没有内容可看，连上后取整屏', () async {
    final desk = await start();
    desk
      ..sessions = [session('s')]
      ..items['s'] = [agent('m1', '先跑测试'), approval('a')];
    final computers = await pairAll([desk]);
    final chat = computers.all.single.conversation('s')..open(limit: 1);
    await until(() => chat.live);
    final restore = desk.cut();
    await until(() => !computers.all.single.healthy);
    chat.close();
    chat.open(offline: true);
    expect(chat.timeline, isNull);
    restore();
    await until(() => chat.timeline?.item('m1') != null);
  });
}
