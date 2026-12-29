import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/changes_card.dart';
import 'package:tenon_mobile/ui/count_badge.dart';
import 'package:tenon_mobile/ui/request_rows.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

/// Domo `s` 派出的任务。
Session _job(String id, String title) => session(
  id,
  title: title,
  more: {
    'delegatedFrom': {'sessionId': 's', 'delegationId': 'd-$id'},
  },
);

/// 在会话 [id] 里把 [item] 改成已允许。
void _settle(FakeDesk desk, String id, String item, {int seq = 2}) => desk.send(
  StreamData(
    streamId: id,
    event: ItemUpdated(
      sessionId: id,
      seq: seq,
      item: SessionItem.fromJson({...approval(item).toJson(), 'status': 'answered', 'decision': 'allowOnce'}),
    ),
  ),
);

void main() {
  Future<FakeDesk> start(WidgetTester tester) async {
    tester.usePhone();
    return (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
  }

  Iterable<DecideApproval> decided(FakeDesk desk) => desk.commands.whereType<DecideApproval>();

  final sheet = find.byType(BottomSheet);
  final badge = find.byType(CountBadge);
  Finder card(String item) => find.ancestor(of: find.text('要继续吗 $item'), matching: find.byType(RequestCard));
  Finder button(String item, String label) => find.descendant(of: card(item), matching: find.text(label));

  group('Domo 主对话', () {
    Future<(FakeDesk, Computers)> open(WidgetTester tester) async {
      final desk = await start(tester);
      desk
        ..coordinator = 'lead'
        ..sessions = [domo('s', title: '管家'), _job('job', '跑测试')]
        ..activities = [activity('job', status: ExecutionStatus.running, waiting: 1)]
        ..items['s'] = [
          for (var i = 0; i < 20; i++) user('u$i', '第 $i 件'),
          agent('hi', '已经派出去了', status: ItemStatus.completed),
        ]
        ..items['job'] = [approval('a')];
      final computers = await tester.openChat([desk], find.text('已经派出去了'));
      await tester.show(card('a'));
      return (desk, computers);
    }

    testWidgets('派出的任务要审批时能直接处理，发给那个任务，处理完就消失', (tester) async {
      final (desk, _) = await open(tester);
      expect(find.text('跑测试'), findsOneWidget);
      // 已经在这一页里，不再算别的对话。
      expect(badge, findsNothing);
      await tester.tapOn(button('a', '本次允许'));
      await tester.waitFor(() => decided(desk).isNotEmpty);
      expect((decided(desk).single.sessionId, decided(desk).single.approvalId), ('job', 'a'));
      _settle(desk, 'job', 'a');
      desk.push(activity('job', status: ExecutionStatus.running));
      await tester.waitFor(() => card('a').evaluate().isEmpty);
      expect(find.text('跑测试'), findsNothing);
      await tester.waitFor(() => desk.commands.whereType<Unsubscribe>().any((item) => item.streamId == 'job'));
    });

    testWidgets('在别处处理后这里也消失；出错的写明原因，看过就消失', (tester) async {
      final (desk, _) = await open(tester);
      _settle(desk, 'job', 'a');
      desk.push(activity('job', status: ExecutionStatus.failed, updatedAt: 9, text: '磁盘满了'));
      await tester.show(find.text('磁盘满了'));
      expect(card('a'), findsNothing);
      desk
        ..items['job'] = [agent('end', '跑到一半停了', status: ItemStatus.completed)]
        ..entities['job'] = [
          Session.fromJson({..._job('job', '跑测试').toJson(), 'updatedAt': 9}),
          turn('t', ExecutionStatus.failed),
        ];
      await tester.tapOn(find.text('打开对话'));
      await tester.show(find.text('跑到一半停了'));
      await tester.tapOn(find.byTooltip('返回'));
      await tester.show(find.text('已经派出去了'));
      expect(find.text('磁盘满了'), findsNothing);
    });

    testWidgets('从卡片进入任务时取整屏，返回后仍能处理', (tester) async {
      final (desk, _) = await open(tester);
      desk.items['job'] = [for (var i = 0; i < 5; i++) user('j$i', '第 $i 条'), approval('a')];
      await tester.tapOn(find.text('跑测试'));
      await tester.show(find.text('第 0 条'));
      final limits = [
        for (final item in desk.commands.whereType<GetSnapshot>())
          if (item.sessionId == 'job') item.limit,
      ];
      expect(limits, [1, 50]);
      await tester.tapOn(find.byTooltip('返回'));
      await tester.tapOn(button('a', '拒绝'));
      await tester.waitFor(() => decided(desk).isNotEmpty);
      expect(decided(desk).single.decision, ApprovalDecision.deny);
    });

    testWidgets('又来一件时原来的卡片上移，紧接着的点击不算，停稳后才能点', (tester) async {
      final (desk, _) = await open(tester);
      await tester.waitFor(() => desk.credited.contains('job'));
      await tester.pump(const Duration(milliseconds: 320));
      final before = tester.getCenter(button('a', '本次允许'));
      desk
        ..items['two'] = [approval('b')]
        ..push(activity('two', waiting: 1))
        ..changeSessions([...desk.sessions, _job('two', '发布')]);
      await tester.show(card('b'));
      expect(tester.getCenter(button('a', '本次允许')).dy, lessThan(before.dy));
      // 正要点原来那一件。
      await tester.tapAt(before);
      await tester.tap(button('b', '本次允许'), warnIfMissed: false);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 20));
      expect(decided(desk), isEmpty);
      await tester.tapOn(button('b', '本次允许'));
      await tester.waitFor(() => decided(desk).isNotEmpty);
      expect(decided(desk).single.sessionId, 'two');
    });

    testWidgets('翻看很早的内容时来了审批，照样提示，点了回到卡片', (tester) async {
      final (desk, _) = await open(tester);
      _settle(desk, 'job', 'a');
      desk.push(activity('job', status: ExecutionStatus.running));
      await tester.waitFor(() => card('a').evaluate().isEmpty);
      await tester.drag(find.byType(TimelineView), const Offset(0, 5000));
      await tester.pumpAndSettle();
      desk
        ..items['two'] = [approval('b')]
        ..push(activity('two', waiting: 1))
        ..changeSessions([...desk.sessions, _job('two', '发布')]);
      await tester.show(find.text('1 件需要你'));
      expect(card('b'), findsNothing);
      await tester.tapOn(find.text('1 件需要你'));
      expect(card('b'), findsOneWidget);
    });

    testWidgets('审批占满一屏时，上面没露出来的新回复不算看过，翻到才算', (tester) async {
      final (desk, _) = await open(tester);
      final more = [for (var i = 0; i < 8; i++) 'n$i'];
      for (final id in more) {
        desk
          ..items[id] = [approval(id)]
          ..push(activity(id, waiting: 1));
      }
      desk.changeSessions([...desk.sessions, for (final id in more) _job(id, id)]);
      final view = find.byType(TimelineView);
      final state = tester.state<TimelineViewState>(view);
      await tester.waitFor(() {
        state.follow();
        return more.where((id) => card(id).evaluate().isNotEmpty).length > 2 &&
            find.text('已经派出去了').hitTestable().evaluate().isEmpty;
      });
      expect(state.atEnd, isFalse);
      for (var i = 0; i < 40 && find.text('已经派出去了').hitTestable().evaluate().isEmpty; i++) {
        await tester.drag(view, const Offset(0, 120));
        await tester.pump();
      }
      await tester.drag(view, const Offset(0, 120));
      await tester.pump();
      expect(state.atEnd, isTrue);
    });

    testWidgets('改动汇总还在画面外时，露出它上面的回复不算看过', (tester) async {
      final (desk, _) = await open(tester);
      await tester.waitFor(() => desk.credited.contains('s'));
      desk
        ..emit(
          added(
            2,
            ToolItem(
              id: 'edit',
              turnId: 't',
              kind: ToolKind.edit,
              title: 'edit',
              rawInput: null,
              locations: const [],
              status: ItemStatus.completed,
              content: const [
                DiffContent(
                  path: 'a.dart',
                  oldText: '',
                  newText: '新',
                  hunks: [],
                  additions: 1,
                  deletions: 0,
                  truncated: false,
                ),
              ],
            ),
          ),
        )
        ..emit(ended(3, 't'));
      final view = find.byType(TimelineView);
      final state = tester.state<TimelineViewState>(view);
      final changes = find.byType(ChangesCard);
      await tester.show(changes);
      await tester.waitFor(() {
        state.follow();
        return state.atEnd;
      });
      double bottom() => tester.getBottomLeft(changes).dy;
      while (bottom() < tester.getBottomLeft(view).dy + 20) {
        await tester.drag(view, const Offset(0, 60));
        await tester.pump();
      }
      expect(find.text('已经派出去了').hitTestable(), findsOneWidget);
      expect(state.atEnd, isFalse);
    });

    testWidgets('任务的提问卡能直接回答，那边没发的话写明会一起发出', (tester) async {
      final desk = await start(tester);
      desk
        ..coordinator = 'lead'
        ..sessions = [domo('s', title: '管家'), _job('job', '跑测试')]
        ..activities = [activity('job', waiting: 1)]
        ..items['s'] = [agent('hi', '已经派出去了', status: ItemStatus.completed)]
        ..items['job'] = [batch('q')];
      final computers = await tester.openChat([desk], find.text('2 个问题等你回答'));
      computers.all.single.conversation('job').draft.text = '先别上线';
      await tester.tapOn(find.text('全部按推荐'));
      await tester.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
      final SendTurn(:sessionId, :text, :answers) = desk.commands.whereType<SendTurn>().single;
      expect((sessionId, text, answers!.itemId), ('job', '先别上线', 'q'));
    });
  });

  testWidgets('子 Agent 要审批时在父对话里就能处理，隔着几层的也算，在别处处理后消失', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [session('s', title: '主任务'), session('kid', parent: 's'), session('deep', parent: 'kid')]
      ..activities = [activity('kid', waiting: 1), activity('deep', waiting: 1)]
      ..items['s'] = [agent('hi', '分头去查', status: ItemStatus.completed)]
      ..items['kid'] = [approval('a')]
      ..items['deep'] = [approval('b')];
    await tester.openChat([desk], find.text('分头去查'));
    await tester.show(card('a'));
    await tester.show(card('b'));
    expect(badge, findsNothing);
    await tester.tapOn(button('b', '本次允许'));
    await tester.waitFor(() => decided(desk).isNotEmpty);
    expect(decided(desk).single.sessionId, 'deep');
    await tester.waitFor(() => desk.credited.containsAll(['kid', 'deep']));
    _settle(desk, 'deep', 'b');
    await tester.waitFor(() => card('b').evaluate().isEmpty);
    _settle(desk, 'kid', 'a');
    await tester.waitFor(() => card('a').evaluate().isEmpty);
  });

  group('返回键旁', () {
    Future<FakeDesk> open(WidgetTester tester, {bool two = true}) async {
      final desk = await start(tester);
      desk
        ..sessions = [session('s', title: '写周报'), session('x', title: '订机票'), session('y', title: '修登录')]
        ..activities = [activity('s', waiting: 1), activity('x', waiting: 1), if (two) activity('y', waiting: 1)]
        ..items['s'] = [approval('own')]
        ..items['x'] = [approval('x')]
        ..items['y'] = [approval('y')];
      await tester.openChat([desk], card('own'));
      return desk;
    }

    testWidgets('写别的对话有几件，自己的不算；点开挑一件处理，处理完回到原来的对话', (tester) async {
      final desk = await open(tester);
      expect(find.descendant(of: badge, matching: find.text('2')), findsOneWidget);
      await tester.tapOn(badge);
      expect(find.text('其他对话有 2 件需要你'), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('写周报')), findsNothing);
      await tester.tapOn(need('订机票'));
      await tester.tapOn(button('x', '本次允许'));
      await tester.waitFor(() => decided(desk).isNotEmpty);
      expect(decided(desk).single.sessionId, 'x');
      desk.push(activity('x'));
      _settle(desk, 'x', 'x');
      await tester.waitFor(() => sheet.evaluate().isEmpty);
      expect(card('own'), findsOneWidget);
      expect(find.descendant(of: badge, matching: find.text('1')), findsOneWidget);
    });

    testWidgets('只有一件时直接打开它，进入那个对话后能返回；都处理完就不显示', (tester) async {
      final desk = await open(tester, two: false);
      await tester.tapOn(badge);
      await tester.show(card('x'));
      await tester.tapOn(find.text('打开对话'));
      expect(find.text('订机票'), findsOneWidget);
      await tester.tapOn(find.byTooltip('返回'));
      expect(card('own'), findsOneWidget);
      desk.push(activity('x'));
      await tester.waitFor(() => badge.evaluate().isEmpty);
    });

    testWidgets('分栏时左栏看得到，不重复显示', (tester) async {
      await open(tester);
      tester.view.physicalSize = const Size(1180, 820) * 3;
      await tester.pump();
      await tester.pump();
      expect(find.descendant(of: find.byType(SessionPage), matching: badge), findsNothing);
    });
  });

  group('读取失败', () {
    testWidgets('写明原因，重试成功后显示内容', (tester) async {
      final desk = await start(tester);
      var broken = true;
      desk
        ..sessions = [session('s', title: '写周报')]
        ..items['s'] = [agent('hi', '写好了', status: ItemStatus.completed)]
        ..answer = (request) => broken && request.command is GetSnapshot
            ? Error(
                requestId: request.requestId,
                error: const CommandError(code: 'InternalError', message: '数据库坏了'),
              )
            : null;
      await tester.openChat([desk], find.text('没能加载这个对话'));
      expect(find.textContaining('数据库坏了'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      broken = false;
      await tester.tapOn(find.text('重试'));
      await tester.show(find.text('写好了'));
      expect(find.text('没能加载这个对话'), findsNothing);
    });

    testWidgets('断线不算失败，重连后自己取到', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions = [session('s', title: '写周报')]
        ..items['s'] = [agent('hi', '写好了', status: ItemStatus.completed)]
        // 读取途中断线。
        ..answer = (request) => request.command is GetSnapshot ? const Pong() : null;
      await tester.openChat([desk], find.byType(CircularProgressIndicator));
      final restore = desk.cut();
      await tester.waitOffline();
      await tester.show(find.text('连上后才能看到这个对话的内容。'));
      expect(find.text('没能加载这个对话'), findsNothing);
      desk.answer = null;
      restore();
      await tester.show(find.text('写好了'));
    });

    testWidgets('有内容但接不上更新时，内容留着，说明并能重试', (tester) async {
      final desk = await start(tester);
      var broken = true;
      desk
        ..sessions = [session('s', title: '写周报')]
        ..items['s'] = [agent('hi', '写好了', status: ItemStatus.completed)]
        ..answer = (request) => broken && request.command is Subscribe
            ? Error(
                requestId: request.requestId,
                error: const CommandError(code: 'InternalError', message: ''),
              )
            : null;
      await tester.openChat([desk], find.text('没能加载这个对话'));
      expect(find.text('写好了'), findsOneWidget);
      broken = false;
      await tester.tapOn(find.text('重试'));
      await tester.waitFor(() => find.text('没能加载这个对话').evaluate().isEmpty);
      expect(find.text('写好了'), findsOneWidget);
    });

    testWidgets('电脑版本太旧时提示升级', (tester) async {
      final desk = await start(tester);
      desk
        ..paging = false
        ..sessions = [session('s', title: '写周报')];
      await tester.openChat([desk], find.textContaining('请升级那台电脑上的 Tenon'));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('重试'), findsNothing);
      expect(find.byType(TimelineView), findsNothing);
    });
  });
}
