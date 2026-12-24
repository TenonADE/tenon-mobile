import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

void main() {
  Future<FakeDesk> start(WidgetTester tester, {String name = '书房的 Mac'}) async => (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start(name: name);
  }))!;

  /// 启动 App，测试结束时关闭。
  Future<Computers> launch(WidgetTester tester, List<FakeDesk> desks) async {
    tester.usePhone();
    final computers = await tester.pairWith(desks);
    await tester.pumpWidget(TenonApp(computers));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      for (final desk in desks) {
        await tester.runAsync(desk.host.close);
      }
    });
    await tester.waitFor(() => computers.all.every((computer) => computer.sessions != null));
    await tester.pump();
    return computers;
  }

  List<Map<String, Object?>> updates(FakeDesk desk) => [
    for (final command in desk.commands)
      if (command is UpdateSession || command is UpdateGroup || command is UpdateProject || command is RemoveProject)
        command.toJson()..remove('type'),
  ];

  Future<void> hold(WidgetTester tester, String title) async {
    await tester.show(find.text(title));
    await tester.longPress(find.text(title));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> swipe(WidgetTester tester, String title) async {
    await tester.show(find.text(title));
    await tester.drag(find.text(title), const Offset(-160, 0));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  /// 点滑开的那一行，标题已经移出屏幕，点它还露着的部分。
  Future<void> tapOpened(WidgetTester tester, String title) =>
      tester.tapAt(Offset(120, tester.getCenter(find.text(title)).dy));

  final sheet = find.byType(BottomSheet);
  Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));

  testWidgets('按文件夹显示，并随推送和列表变化更新，断线时标出离线', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [
        session('a', title: '整理下载文件夹'),
        session('b', title: '写周报', projectId: 'tmp'),
        session('c', title: '内部步骤', parent: 'a'),
      ]
      ..activities = [activity('a', status: ExecutionStatus.running)];
    await launch(tester, [desk]);

    await tester.show(mark('进行中'));
    for (final text in ['书房的 Mac', '直连', 'tenon', '无项目', '整理下载文件夹', '写周报']) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.text('内部步骤'), findsNothing);
    await tester.tapOn(find.bySemanticsLabel('“整理下载文件夹”的子任务'));
    expect(find.text('内部步骤'), findsOneWidget);

    desk.push(activity('a', status: ExecutionStatus.failed));
    await tester.show(mark('出错了'));
    expect(find.text('1 件需要你'), findsOneWidget);

    desk.changeSessions([session('a', title: '整理下载文件夹', pinned: true), session('d', title: '新任务')]);
    await tester.show(find.text('新任务'));
    expect(find.byIcon(Icons.push_pin_outlined), findsOneWidget);
    expect(find.text('写周报'), findsNothing);

    await tester.runAsync(() async {
      await desk.host.close();
      await desk.host.sockets.last.close();
    });
    await tester.show(find.textContaining('正在重连'));
    expect(find.text('离线'), findsOneWidget);
    // 离线时不能改，不弹菜单。
    await hold(tester, '新任务');
    expect(sheet, findsNothing);
  });

  testWidgets('收起的电脑和项目重启后仍收起，标出里面最要紧的状态', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [session('a', title: '写周报')]
      ..activities = [activity('a', waiting: 1)];
    final computers = await launch(tester, [desk]);
    await tester.tapOn(find.text('tenon'));
    expect(find.text('写周报'), findsNothing);
    expect(mark('等你处理'), findsOneWidget);
    await tester.tapOn(find.text('书房的 Mac'));
    expect(find.text('tenon'), findsNothing);
    expect(mark('等你处理'), findsOneWidget);
    final folded = await tester.runAsync(() => const FlutterSecureStorage().read(key: 'view'));
    expect(folded, contains('computer:${computers.all.single.host.id}'));
  });

  testWidgets('点“N 件需要你”切到那个页签', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [session('a', title: '写周报')]
      ..activities = [activity('a', waiting: 2)];
    await launch(tester, [desk]);
    await tester.tapOn(find.text('2 件需要你'));
    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 1);
  });

  testWidgets('长按对话：三种置顶三选一，再点取消；提醒、分组、改名、归档', (tester) async {
    final desk = await start(tester);
    desk.sessions = [
      session(
        'a',
        title: '写周报',
        more: {
          'pin': {'scope': 'global', 'at': 1},
        },
      ),
      session(
        'b',
        title: '订机票',
        more: {
          'group': {'id': 'g', 'name': '出差', 'updatedAt': 1},
        },
      ),
    ];
    await launch(tester, [desk]);

    await hold(tester, '写周报');
    await tester.tapOn(inSheet('置顶'));
    expect(find.descendant(of: sheet, matching: find.byIcon(Icons.check)), findsOneWidget);
    await tester.tapOn(inSheet('在 tenon'));
    expect(sheet, findsNothing);
    await hold(tester, '写周报');
    await tester.tapOn(inSheet('置顶'));
    await tester.tapOn(inSheet('全局'));

    await hold(tester, '写周报');
    await tester.tapOn(inSheet('稍后提醒'));
    await tester.tapOn(inSheet('明天早上'));

    await hold(tester, '写周报');
    await tester.tapOn(inSheet('对话分组'));
    expect(inSheet('移出分组'), findsNothing);
    await tester.tapOn(inSheet('出差'));
    await hold(tester, '订机票');
    await tester.tapOn(inSheet('对话分组'));
    await tester.tapOn(inSheet('移出分组'));

    await hold(tester, '写周报');
    await tester.tapOn(inSheet('改名'));
    await tester.enterText(find.byType(TextField), '写月报');
    await tester.tapOn(find.text('保存'));
    await hold(tester, '写周报');
    await tester.tapOn(inSheet('归档'));

    await tester.waitFor(() => updates(desk).length == 7);
    final now = DateTime.now();
    expect(updates(desk), [
      {'sessionId': 'a', 'pin': 'project'},
      {'sessionId': 'a', 'pin': null},
      {'sessionId': 'a', 'snoozedUntil': DateTime(now.year, now.month, now.day + 1, 9).millisecondsSinceEpoch},
      {
        'sessionId': 'a',
        'group': {'id': 'g', 'name': '出差'},
      },
      {'sessionId': 'b', 'group': null},
      {'sessionId': 'a', 'title': '写月报'},
      {'sessionId': 'a', 'archived': true},
    ]);
  });

  testWidgets('自选提醒时间，依次选日期和时间', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('a', title: '写周报')];
    await launch(tester, [desk]);
    await hold(tester, '写周报');
    await tester.tapOn(inSheet('稍后提醒'));
    await tester.tapOn(inSheet('自选时间…'));
    await tester.tapOn(find.text('确定'));
    await tester.tapOn(find.text('确定'));
    await tester.waitFor(() => updates(desk).isNotEmpty);
    final at = DateTime.fromMillisecondsSinceEpoch(updates(desk).single['snoozedUntil']! as int);
    expect(at.difference(DateTime.now()).inMinutes, inInclusiveRange(57, 60));
  });

  testWidgets('长按分组：改名、新建对话、解散；项目分组的新建和改名', (tester) async {
    final desk = await start(tester);
    Map<String, Object?> group(String id, String name) => {
      'group': {'id': id, 'name': name, 'updatedAt': 1},
    };
    desk.sessions = [
      session('a', title: '订机票', more: group('g', '出差')),
      session('b', title: '订酒店', more: group('g', '出差')),
      session('c', title: '写周报', projectId: 'tmp', more: group('g', '出差')),
    ];
    await launch(tester, [desk]);
    await tester.show(find.text('订机票'));
    // “无项目”里只有一个成员，分组名写在行尾。
    expect(find.text('出差'), findsNWidgets(2));

    Future<void> holdGroup() async {
      await tester.longPress(find.text('出差').first);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await holdGroup();
    expect(inSheet('另有 1 个在：无项目'), findsOneWidget);
    await tester.tapOn(inSheet('改名'));
    await tester.enterText(find.byType(TextField), '去北京');
    await tester.tapOn(find.text('保存'));
    await holdGroup();
    await tester.tapOn(inSheet('全部归档'));
    await holdGroup();
    await tester.tapOn(inSheet('解散分组'));
    await tester.waitFor(() => updates(desk).length == 5);
    expect(updates(desk), [
      {'list': 'sessions', 'groupId': 'g', 'name': '去北京'},
      for (final id in ['a', 'b', 'c']) {'sessionId': id, 'archived': true},
      {'list': 'sessions', 'groupId': 'g', 'name': null},
    ]);

    await holdGroup();
    await tester.tapOn(inSheet('在分组里新建对话'));
    expect(find.text('建好后加入“出差”分组'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));

    await hold(tester, 'tenon');
    await tester.tapOn(inSheet('项目分组'));
    await tester.tapOn(inSheet('新建分组…'));
    await tester.enterText(find.byType(TextField), '工作');
    await tester.tapOn(find.text('保存'));
    await tester.waitFor(() => updates(desk).length == 6);
    expect(updates(desk).last['projectId'], 'p');
    expect((updates(desk).last['group']! as Map)['name'], '工作');

    desk.projects = [
      const Project(
        id: 'p',
        deviceId: 'host',
        name: 'tenon',
        path: '/tenon',
        group: Group(id: 'w', name: '工作'),
      ),
    ];
    desk.send(const ListChanged(list: ListChangedList.projects));
    await hold(tester, '工作');
    await tester.tapOn(inSheet('解散分组'));
    await tester.waitFor(() => updates(desk).length == 7);
    expect(updates(desk).last, {'list': 'projects', 'groupId': 'w', 'name': null});
  });

  testWidgets('左滑对话出现稍后提醒和归档，同时只滑开一行，点这一行只收起', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('a', title: '写周报', updatedAt: 2), session('b', title: '订机票', updatedAt: 1)];
    await launch(tester, [desk]);
    // 末尾没有提醒中的对话时不显示那一项，页面上的“稍后提醒”都是滑出来的。
    expect(find.text('稍后提醒'), findsNothing);
    await swipe(tester, '写周报');
    expect(find.text('稍后提醒'), findsOneWidget);
    await swipe(tester, '订机票');
    expect(find.text('归档'), findsOneWidget);
    await tapOpened(tester, '订机票');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('归档'), findsNothing);
    expect(find.byType(SessionPage), findsNothing);

    await swipe(tester, '写周报');
    await tester.tapOn(find.text('稍后提醒'));
    await tester.tapOn(inSheet('1 小时后'));
    await swipe(tester, '订机票');
    await tester.tapOn(find.text('归档'));
    await tester.waitFor(() => updates(desk).length == 2);
    expect(updates(desk).first.keys, ['sessionId', 'snoozedUntil']);
    expect(updates(desk).last, {'sessionId': 'b', 'archived': true});
  });

  testWidgets('旧版电脑只有全局置顶，用 pinned 读写，没有提醒和分组', (tester) async {
    final desk = await start(tester);
    desk
      ..organizes = false
      ..sessions = [session('a', title: '写周报', pinned: true), session('b', title: '订机票')];
    await launch(tester, [desk]);
    await hold(tester, '写周报');
    for (final text in ['稍后提醒', '对话分组']) {
      expect(inSheet(text), findsNothing);
    }
    await tester.tapOn(inSheet('取消置顶'));
    await hold(tester, '订机票');
    await tester.tapOn(inSheet('置顶'));
    expect(sheet, findsNothing);
    await tester.waitFor(() => updates(desk).length == 2);
    expect(updates(desk), [
      {'sessionId': 'a', 'pinned': false},
      {'sessionId': 'b', 'pinned': true},
    ]);
    await swipe(tester, '订机票');
    expect(find.text('归档'), findsOneWidget);
    expect(find.text('稍后提醒'), findsNothing);
    await tapOpened(tester, '订机票');
    await tester.pump(const Duration(seconds: 1));
    await tester.longPress(find.text('tenon').last);
    await tester.pump(const Duration(seconds: 1));
    expect(inSheet('改名'), findsOneWidget);
    expect(inSheet('项目分组'), findsNothing);
  });

  testWidgets('总管和话题没有提醒和分组，总管派出的没有分组，子助手没有菜单', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        session(
          'agent',
          title: '管家',
          projectId: 'tmp',
          more: {
            'plugins': [
              {'pluginId': 'lead'},
            ],
          },
        ),
        session('topic', title: '搬家', projectId: 'tmp', more: {'topicOf': 'agent'}),
        session(
          'job',
          title: '查价格',
          more: {
            'delegatedFrom': {'sessionId': 'agent', 'delegationId': 'd'},
          },
        ),
        session('helper', title: '比较', parent: 'job'),
      ];
    await launch(tester, [desk]);
    await tester.show(find.text('派出 1'));
    await tester.tapOn(find.bySemanticsLabel('“管家”的子任务'));
    await tester.tapOn(find.bySemanticsLabel('“查价格”的子任务'));
    for (final (title, items) in [
      ('管家', ['改名', '归档']),
      ('搬家', ['改名', '归档']),
      ('查价格', ['改名', '置顶', '稍后提醒', '归档']),
    ]) {
      await hold(tester, title);
      for (final text in ['改名', '置顶', '稍后提醒', '对话分组', '归档']) {
        expect(inSheet(text), items.contains(text) ? findsOneWidget : findsNothing, reason: '$title $text');
      }
      await tester.tapAt(const Offset(10, 10));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
    await hold(tester, '比较');
    expect(sheet, findsNothing);
  });

  testWidgets('活动视图的开关重启后保留，“稍后提醒”和“更早”一次只展开一个，范围在设置里改', (tester) async {
    final desk = await start(tester);
    final now = DateTime.now();
    int ago(Duration duration) => now.subtract(duration).millisecondsSinceEpoch;
    desk
      ..sessions = [
        session('run', title: '跑测试', updatedAt: ago(Duration.zero)),
        session('old', title: '上周的事', updatedAt: ago(const Duration(days: 7))),
        session('yesterday', title: '四十小时前', updatedAt: ago(const Duration(hours: 40))),
        session('later', title: '回头再看', more: {'snoozedUntil': now.millisecondsSinceEpoch + 7200000}),
      ]
      ..activities = [activity('run', status: ExecutionStatus.running)];
    final computers = await launch(tester, [desk]);
    expect(find.text('更早'), findsNothing);
    await tester.tapOn(find.byTooltip('活动视图'));
    expect(find.text('运行中 1'), findsOneWidget);
    expect(find.text('四十小时前'), findsNothing);

    await tester.tapOn(find.text('更早'));
    expect(find.text('上周的事'), findsOneWidget);
    await tester.tapOn(find.text('稍后提醒'));
    expect(find.text('回头再看'), findsOneWidget);
    expect(find.text('上周的事'), findsNothing);

    await tester.tapOn(find.text('设置'));
    await tester.tapOn(find.text('最近范围'));
    await tester.tapOn(inSheet('最近 48 小时'));
    await tester.tapOn(find.text('任务').last);
    expect(find.text('最近 48 小时'), findsOneWidget);
    expect(find.text('四十小时前'), findsOneWidget);
    expect(computers.view.activity, isTrue);
  });

  testWidgets('活动视图的“运行中”超过 5 条时收起其余，能收起的不足 2 条时全部显示；按文件夹时在跑的始终显示', (tester) async {
    final desk = await start(tester);
    final now = DateTime.now().millisecondsSinceEpoch;
    void run(int count) => desk
      ..sessions = [for (var i = 1; i <= count; i++) session('s$i', title: '任务 $i', updatedAt: now - i * 1000)]
      ..activities = [for (var i = 1; i <= count; i++) activity('s$i', status: ExecutionStatus.running)];
    run(7);
    await launch(tester, [desk]);
    expect(find.textContaining('任务 '), findsNWidgets(7));
    await tester.tapOn(find.byTooltip('活动视图'));
    expect(find.text('运行中 7'), findsOneWidget);
    expect(find.textContaining('任务 '), findsNWidgets(5));
    expect(find.text('任务 6'), findsNothing);
    await tester.tapOn(find.text('再显示 2 个'));
    expect(find.textContaining('任务 '), findsNWidgets(7));
    await tester.tapOn(find.text('收起'));
    expect(find.textContaining('任务 '), findsNWidgets(5));

    run(6);
    desk.changeSessions(desk.sessions);
    await tester.show(find.text('运行中 6'));
    expect(find.textContaining('任务 '), findsNWidgets(6));
    expect(find.textContaining('再显示'), findsNothing);
  });

  testWidgets('活动视图里，子任务要处理的父任务仍在列表里，收起时标出来', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [session('a', title: '写周报'), session('b', title: '查数据', parent: 'a')]
      ..activities = [activity('a', status: ExecutionStatus.running), activity('b', waiting: 1)];
    await launch(tester, [desk]);
    await tester.tapOn(find.byTooltip('活动视图'));
    expect(find.text('1 件需要你'), findsOneWidget);
    expect(find.text('运行中 1'), findsOneWidget);
    expect(find.text('写周报'), findsOneWidget);
    expect(mark('等你处理'), findsOneWidget);
    expect(mark('进行中'), findsNothing);
    await tester.tapOn(find.bySemanticsLabel('“写周报”的子任务'));
    expect(mark('等你处理'), findsOneWidget);
    expect(mark('进行中'), findsOneWidget);
  });

  testWidgets('到了提醒时间自己回到原处，打开看过并返回后清除', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [
        session('a', title: '写周报', more: {'snoozedUntil': DateTime.now().millisecondsSinceEpoch + 1500}),
      ]
      ..items['a'] = [agent('m', '写好了', status: ItemStatus.completed)];
    await launch(tester, [desk]);
    expect(find.text('写周报'), findsNothing);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1600)));
    await tester.pump(const Duration(seconds: 2));
    await tester.show(find.text('写周报'));
    expect(mark('未读'), findsOneWidget);
    expect(updates(desk), isEmpty);

    await tester.tapOn(find.text('写周报'));
    await tester.show(find.text('写好了'));
    await tester.tapOn(find.byTooltip('返回'));
    await tester.waitFor(() => updates(desk).isNotEmpty);
    expect(updates(desk).single, {'sessionId': 'a', 'snoozedUntil': null});
  });

  testWidgets('已归档在单独一页，能搜索、打开和恢复；搜索页按标题找', (tester) async {
    final desk = await start(tester);
    desk.sessions = [
      session('a', title: '写周报'),
      session('x', title: '旧方案', more: {'archived': true}),
      session('y', title: '旧报价', more: {'archived': true}),
    ];
    await launch(tester, [desk]);
    expect(find.text('旧方案'), findsNothing);
    await tester.tapOn(find.text('已归档'));
    await tester.show(find.text('旧方案'));
    expect(find.text('写周报'), findsNothing);
    await tester.enterText(find.byType(TextField), '报价');
    await tester.pump();
    expect(find.text('旧方案'), findsNothing);
    await tester.tapOn(find.text('旧报价'));
    expect(find.byType(SessionPage), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    await tester.tapOn(find.text('恢复'));
    await tester.waitFor(() => updates(desk).isNotEmpty);
    expect(updates(desk).single, {'sessionId': 'y', 'archived': false});
    desk.changeSessions([session('a', title: '写周报'), session('y', title: '旧报价')]);
    await tester.show(find.text('还没有归档的任务'));
    await tester.tapOn(find.byTooltip('返回'));

    await tester.tapOn(find.byTooltip('搜索'));
    await tester.enterText(find.byType(TextField), '周报');
    await tester.pump();
    expect(find.text('旧报价'), findsNothing);
    await tester.tapOn(find.descendant(of: find.byType(ListView).last, matching: find.text('写周报')));
    expect(find.byType(SessionPage), findsOneWidget);
  });

  testWidgets('窄屏和最大字号下不溢出，标题仍看得到', (tester) async {
    final desk = await start(tester, name: '放在书房里的那台名字很长的 Mac');
    final other = await start(tester, name: '客厅的 Mac');
    final now = DateTime.now().millisecondsSinceEpoch;
    desk
      ..sessions = [
        session(
          'a',
          title: '一个标题很长很长的任务，说了好多好多事情',
          updatedAt: now,
          more: {
            'group': {'id': 'g', 'name': '名字也很长的一个分组', 'updatedAt': 1},
          },
        ),
        session(
          'b',
          title: '同组的另一个标题也很长的任务',
          updatedAt: now,
          more: {
            'group': {'id': 'g', 'name': '名字也很长的一个分组', 'updatedAt': 1},
          },
        ),
        session('c', title: '子助手做的事情也有很长的标题', parent: 'a', updatedAt: now),
        session('d', title: '到了提醒时间的任务', more: {'snoozedUntil': now - 1000}),
      ]
      ..activities = [activity('a', status: ExecutionStatus.running)];
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await launch(tester, [desk, other]);
    tester.view.physicalSize = const Size(320 * 3, 568 * 3);
    await tester.pump();
    await tester.tapOn(find.byTooltip('活动视图'));
    await tester.tapOn(find.byTooltip('活动视图'));
    await tester.scrollUntilVisible(find.textContaining('一个标题很长'), 100, scrollable: find.byType(Scrollable).first);
    expect(tester.getSize(find.textContaining('一个标题很长')).width, greaterThan(60));
    await hold(tester, '一个标题很长很长的任务，说了好多好多事情');
    await tester.tapOn(inSheet('稍后提醒'));
    // 溢出会作为异常让测试失败。
    expect(tester.takeException(), isNull);
  });
}
