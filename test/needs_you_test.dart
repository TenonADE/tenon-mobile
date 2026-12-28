import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/home_page.dart';
import 'package:tenon_mobile/ui/needs_you_page.dart';
import 'package:tenon_mobile/ui/request_rows.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

/// 会话 `s` 里等处理的审批，标题里带 [id]。
SessionItem _settled(String id, {String? device}) => SessionItem.fromJson({
  ...approval(id).toJson(),
  'status': 'answered',
  'decision': 'allowOnce',
  if (device != null) 'answeredOn': {'deviceId': 'd', 'name': device},
});

void main() {
  late FakeDesk desk;
  late Computers computers;
  var seq = 1;

  /// 打开“需要你”页签，[items] 是任务 `s` 的内容。
  Future<void> launch(WidgetTester tester, List<SessionItem> items) async {
    tester.usePhone();
    seq = 1;
    desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..sessions = [session('s', title: '发布新版')]
      ..activities = [activity('s', status: ExecutionStatus.running, waiting: items.length)]
      ..items['s'] = items;
    computers = await tester.pairWith([desk]);
    await tester.pumpWidget(TenonApp(computers));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      await tester.runAsync(desk.host.close);
    });
    await tester.waitFor(() => computers.all.single.sessions != null);
    await tester.tapOn(find.descendant(of: find.byType(TabDock), matching: find.text('需要你')));
  }

  /// 卡片刚出现或移位后要等一会儿才接受点击，用的是真实时间。
  Future<void> wait(WidgetTester tester) =>
      tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 320)));

  Future<void> openSheet(WidgetTester tester) async {
    desk.credited.clear();
    await tester.tapOn(find.text('发布新版'));
    await tester.waitFor(() => desk.credited.contains('s'));
    await wait(tester);
  }

  Future<void> update(WidgetTester tester, SessionItem item) async =>
      desk.send(StreamData(streamId: 's', event: updated(++seq, item)));

  Iterable<T> sent<T extends Command>() => desk.commands.whereType<T>();

  final sheet = find.byType(BottomSheet);
  Finder button(String id, String label) => find.descendant(
    of: find.ancestor(of: find.text('要继续吗 $id'), matching: find.byType(RequestCard)),
    matching: find.text(label),
  );

  testWidgets('点开才订阅并只取一条，几件都处理完后自己收起并取消订阅', (tester) async {
    await launch(tester, [approval('a'), approval('b')]);
    expect(sent<Subscribe>(), isEmpty);

    await openSheet(tester);
    expect(sent<GetSnapshot>().single.limit, 1);
    await tester.tapOn(button('a', '本次允许'));
    await tester.waitFor(() => sent<DecideApproval>().isNotEmpty);
    final before = tester.getRect(button('b', '本次允许'));
    await update(tester, _settled('a'));
    await tester.show(find.textContaining('已允许（本次）'));
    expect(tester.getRect(button('b', '本次允许')), before);
    await wait(tester);
    await tester.ensureVisible(button('b', '拒绝'));
    await tester.pump();
    await tester.tapOn(button('b', '拒绝'));
    await tester.waitFor(() => sent<DecideApproval>().length == 2);
    expect(sent<DecideApproval>().last.approvalId, 'b');

    desk.push(activity('s', status: ExecutionStatus.running));
    await update(tester, _settled('b'));
    await tester.show(find.text('这里没有要处理的事了'));
    await tester.waitFor(() => sheet.evaluate().isEmpty);
    expect(find.text('暂时没有要你处理的事'), findsOneWidget);
    await tester.waitFor(() => sent<Unsubscribe>().isNotEmpty);
  });

  testWidgets('连点一行时，第二下不会落到弹层的按钮上', (tester) async {
    await launch(tester, [approval('a')]);
    await tester.tapOn(find.text('发布新版'));
    await tester.show(button('a', '本次允许'));
    await tester.tap(button('a', '本次允许'));
    await tester.pump();
    expect(sent<DecideApproval>(), isEmpty);
  });

  testWidgets('在别处处理后写明是哪台设备，期间又有新的就不收起', (tester) async {
    await launch(tester, [approval('a')]);
    await openSheet(tester);
    await update(tester, _settled('a', device: '客厅的 Mac'));
    await tester.show(find.textContaining('已在 客厅的 Mac 上允许'));
    await update(tester, approval('b'));
    await tester.show(button('b', '本次允许'));
    await tester.pump(const Duration(seconds: 3));
    expect(sheet, findsOneWidget);
    expect(find.text('这里没有要处理的事了'), findsNothing);
  });

  testWidgets('打开时已经处理完，说明后收起；任务被删除时写明，不再显示卡片', (tester) async {
    await launch(tester, []);
    desk.push(activity('s', waiting: 1));
    await tester.tapOn(find.text('发布新版'));
    await tester.show(find.text('这里没有要处理的事了'));
    await tester.waitFor(() => sheet.evaluate().isEmpty);

    desk.items['s'] = [approval('a')];
    await openSheet(tester);
    expect(button('a', '本次允许'), findsOneWidget);
    desk.changeSessions([]);
    await tester.show(find.text('这个对话已经删除或归档。'));
    expect(find.byType(RequestCard), findsNothing);
    expect(find.text('打开对话'), findsNothing);
  });

  testWidgets('断线时不能提交，写明原因', (tester) async {
    await launch(tester, [approval('a')]);
    await openSheet(tester);
    await tester.runAsync(() async {
      await desk.host.close();
      await desk.host.sockets.last.close();
    });
    await tester.show(find.text('连上电脑后才能提交。'));
    expect(find.descendant(of: sheet, matching: find.textContaining('正在重连')), findsOneWidget);
    await tester.tapOn(button('a', '本次允许'));
    expect(sent<DecideApproval>(), isEmpty);
  });

  testWidgets('提问卡可以直接回答，任务里没发的话写明会一起发出', (tester) async {
    await launch(tester, [batch('q')]);
    computers.all.single.conversation('s').draft.text = '先别上线';
    await openSheet(tester);
    expect(find.text('你在这个对话里写了还没发的话会和回答一起发出：先别上线'), findsOneWidget);
    await tester.tapOn(find.text('全部按推荐'));
    await tester.waitFor(() => sent<SendTurn>().isNotEmpty);
    final SendTurn(:text, :answers) = sent<SendTurn>().single;
    expect((text, answers!.itemId, answers.results.map((result) => result.option).join()), ('先别上线', 'q', '00'));
  });

  testWidgets('进入任务时按整屏重新取，回来后马上再点开也能处理', (tester) async {
    await launch(tester, [approval('a')]);
    await openSheet(tester);
    await tester.tapOn(find.text('打开对话'));
    await tester.waitFor(() => sent<GetSnapshot>().length == 2);
    expect(sent<GetSnapshot>().last.limit, 50);

    // 会话页退场的动画还没放完。
    await tester.show(find.byTooltip('返回'));
    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tapAt(tester.getCenter(find.descendant(of: find.byType(NeedsYouPage), matching: find.text('发布新版'))));
    await tester.waitFor(() => find.byType(SessionPage).evaluate().isEmpty);
    await update(tester, _settled('a', device: '客厅的 Mac'));
    await tester.show(find.descendant(of: sheet, matching: find.textContaining('已在 客厅的 Mac 上允许')));
  });

  testWidgets('处理后断线，会话页仍看上次的整屏，卡片是处理后的结果', (tester) async {
    await launch(tester, [
      agent('m1', '先跑测试', status: ItemStatus.completed),
      approval('a'),
      agent('m2', '等你确认', status: ItemStatus.completed),
    ]);
    // 先完整打开过一次。
    await openSheet(tester);
    await tester.tapOn(find.text('打开对话'));
    await tester.show(find.text('先跑测试'));
    await tester.tapOn(find.byTooltip('返回'));
    await openSheet(tester);
    expect(sent<GetSnapshot>().last.limit, 1);
    await tester.tapOn(button('a', '本次允许'));
    await tester.waitFor(() => sent<DecideApproval>().isNotEmpty);
    await update(tester, _settled('a'));
    await tester.waitFor(() => sheet.evaluate().isEmpty);

    desk.cut();
    await tester.waitFor(() => !computers.all.single.healthy);
    await tester.tapOn(find.text('发布新版'));
    await tester.tapOn(find.text('打开对话'));
    expect(find.text('先跑测试'), findsOneWidget);
    expect(find.text('等你确认'), findsOneWidget);
    expect(find.textContaining('已允许（本次）'), findsOneWidget);
    expect(find.byType(RequestCard), findsNothing);
  });

  testWidgets('只在弹层里取到过新回复时，断线后看旧内容不算看过', (tester) async {
    List<Entity> latest(int updatedAt) => [
      session('s', title: '发布新版', updatedAt: updatedAt),
      turn('t$updatedAt', ExecutionStatus.completed),
    ];
    await launch(tester, [agent('m1', '先跑测试', status: ItemStatus.completed), batch('a')]);
    desk.entities['s'] = latest(5);
    // 先完整打开过一次。
    await openSheet(tester);
    await tester.tapOn(find.text('打开对话'));
    await tester.show(find.text('先跑测试'));
    await tester.tapOn(find.byTooltip('返回'));

    final computer = computers.all.single;
    desk
      ..items['s'] = [
        agent('m1', '先跑测试', status: ItemStatus.completed),
        batch('a', status: QuestionBatchItemStatus.answered),
        agent('m2', '新的回复', status: ItemStatus.completed),
        batch('b'),
      ]
      ..entities['s'] = latest(9)
      ..push(activity('s', status: ExecutionStatus.completed, waiting: 1, updatedAt: 9));
    await tester.waitFor(() => computer.unseen('s'));
    await openSheet(tester);
    await tester.tapAt(const Offset(20, 20));
    await tester.waitFor(() => sheet.evaluate().isEmpty);

    desk.cut();
    await tester.waitFor(() => !computer.healthy);
    await tester.tapOn(find.text('发布新版'));
    await tester.tapOn(find.text('打开对话'));
    expect(find.text('先跑测试'), findsOneWidget);
    expect(find.text('新的回复'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(computer.unseen('s'), isTrue);
  });

  testWidgets('只在弹层里看过的会话，断线时进去说明看不到，连上后取整屏', (tester) async {
    await launch(tester, [agent('m1', '先跑测试', status: ItemStatus.completed), approval('a')]);
    await openSheet(tester);
    final restore = desk.cut();
    await tester.show(find.text('连上电脑后才能提交。'));
    expect(button('a', '本次允许'), findsOneWidget);
    await tester.tapOn(find.text('打开对话'));
    expect(find.text('连上后才能看到这个对话的内容。'), findsOneWidget);
    expect(find.byType(RequestCard), findsNothing);
    restore();
    await tester.show(find.text('先跑测试'));
    expect(button('a', '本次允许'), findsOneWidget);
  });

  testWidgets('弹层开着时断线，恢复后能接着处理；期间归档的写明并删除草稿', (tester) async {
    await launch(tester, [approval('a')]);
    final computer = computers.all.single;
    computer.conversation('s').draft.text = '先别上线';
    expect(await tester.savedDrafts(), {'s': '先别上线'});
    await openSheet(tester);
    var restore = desk.cut();
    await tester.show(find.text('连上电脑后才能提交。'));
    restore();
    await tester.waitFor(() => find.text('连上电脑后才能提交。').evaluate().isEmpty);
    await tester.tapOn(button('a', '本次允许'));
    await tester.waitFor(() => sent<DecideApproval>().isNotEmpty);

    restore = desk.cut();
    await tester.waitFor(() => !computer.healthy);
    desk.sessions = [];
    restore();
    await tester.show(find.text('这个对话已经删除或归档。'));
    expect(find.byType(RequestCard), findsNothing);
    expect(await tester.savedDrafts(), isEmpty);
  });

  testWidgets('多层子 Agent 的待办合到所属对话，审批分别发给实际会话', (tester) async {
    await launch(tester, []);
    desk
      ..items['x'] = [approval('x')]
      ..items['y'] = [approval('y')]
      ..activities = [
        for (final id in ['x', 'y', 'z']) activity(id, waiting: 1),
      ]
      ..changeSessions([
        session('z', parent: 'other', createdAt: 9),
        session('y', parent: 'x', createdAt: 5),
        session('x', parent: 's', createdAt: 5),
        session('other', title: '写周报'),
        session('s', title: '发布新版'),
      ]);
    await tester.show(find.text('写周报'));
    expect(find.text('发布新版'), findsOneWidget);
    expect(find.text('2 件需要你'), findsOneWidget);
    await tester.tapOn(find.text('发布新版'));
    await tester.show(button('x', '本次允许'));
    await tester.show(button('y', '拒绝'));
    await wait(tester);
    await tester.tapOn(button('x', '本次允许'));
    await tester.tapOn(button('y', '拒绝'));
    await tester.waitFor(() => sent<DecideApproval>().length == 2);
    expect(sent<DecideApproval>().map((c) => (c.sessionId, c.approvalId, c.decision)), [
      ('x', 'x', ApprovalDecision.allowOnce),
      ('y', 'y', ApprovalDecision.deny),
    ]);
  });
}
