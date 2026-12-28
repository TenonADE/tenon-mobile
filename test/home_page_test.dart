import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/home_page.dart';
import 'package:tenon_mobile/ui/needs_you_page.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/sessions_page.dart';
import 'package:tenon_mobile/ui/task_row.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_relay.dart';

void main() {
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
    return computers;
  }

  Future<FakeDesk> start(WidgetTester tester, {String name = '书房的 Mac'}) async => (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start(name: name);
  }))!;

  Finder tab(String label) => find.descendant(of: find.byType(TabDock), matching: find.text(label));
  Finder badge(String count) => find.descendant(of: find.byType(TabDock), matching: find.text(count));

  testWidgets('角标是所有电脑上等用户处理的对话数，一个对话有几件也只算一个，从“需要你”直接处理子 Agent 的事，也能进它的会话', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    desk
      ..sessions = [session('main', title: '查资料'), session('child', parent: 'main')]
      ..activities = [activity('main', status: ExecutionStatus.running), activity('child', waiting: 2)]
      // 上级会话里还没有子 Agent 那一行。
      ..items['child'] = [
        const ApprovalItem(
          id: 'approval',
          turnId: 't',
          parentItemId: 'tool',
          status: RequestStatus.pending,
          prompt: '要运行吗？',
          options: [ApprovalDecision.allowOnce, ApprovalDecision.deny],
        ),
      ];
    other
      ..sessions = [session('b', title: '写周报')]
      ..activities = [activity('b', waiting: 1)];
    await launch(tester, [desk, other]);

    await tester.show(badge('2'));
    await tester.tapOn(tab('需要你'));
    expect(tester.widget<NeedsYouPage>(find.byType(NeedsYouPage)).entries, hasLength(2));
    expect(find.text('2 件需要你'), findsOneWidget);
    expect(find.text('客厅的 Mac'), findsOneWidget);
    expect(find.text('写周报'), findsOneWidget);

    await tester.tapOn(find.text('查资料'));
    await tester.show(find.text('本次允许'));
    expect(find.byTooltip('返回'), findsNothing);
    await tester.tapOn(find.text('打开对话'));
    await tester.show(find.text('本次允许'));
    expect(find.byType(TabDock), findsNothing);
    expect(find.byType(TextField), findsNothing);

    // 从待办直达时，底部返回到上级，再退一次应回到待办，不再打开子 Agent。
    desk.push(activity('child'));
    await tester.tapOn(find.text('返回'));
    await tester.show(find.byType(TextField));
    expect(find.text('查资料'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    await tester.show(badge('1'));
    expect(find.text('查资料'), findsNothing);

    other.push(activity('b'));
    await tester.show(find.text('暂时没有要你处理的事'));
    expect(tester.widget<TabDock>(find.byType(TabDock)).tabs.map((tab) => tab.badge), everyElement(0));
  });

  testWidgets('切换页签和进出会话后，滚动位置不变', (tester) async {
    final desk = await start(tester);
    desk.sessions = [for (var i = 0; i < 40; i++) session('a$i', title: '任务 $i', updatedAt: 1000 - i)];
    await launch(tester, [desk]);

    await tester.show(find.text('任务 0'));
    await tester.tapOn(find.text('再显示 35 个'));
    await tester.drag(find.text('任务 5'), const Offset(0, -900));
    await tester.pump(const Duration(seconds: 1));
    double offset() => tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
    final before = offset();
    expect(before, greaterThan(500));

    await tester.tapOn(tab('设置'));
    expect(find.text('1.2.3 (4)'), findsOneWidget);
    await tester.tapOn(tab('对话'));
    expect(offset(), before);
    await tester.tapOn(find.text('任务 20'));
    await tester.tapOn(find.byTooltip('返回'));
    expect(offset(), before);
  });

  testWidgets('系统返回从对话回到首页，在首页退出 App；确认框开着时只关确认框，不退下面的页', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('s', title: '写周报')];
    await launch(tester, [desk]);
    // 前台时才会把能不能返回告诉系统。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    var exits = 0;
    bool? handles;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') exits++;
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') handles = call.arguments as bool;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    Future<void> settle() async {
      // 返回由外壳转给里面，晚一帧才开始退场。
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await settle();
    }

    /// Android 从屏幕边缘滑动返回。
    Future<void> swipeBack() async {
      Future<void> send(String method, [Object? arguments]) =>
          tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            SystemChannels.backGesture.name,
            SystemChannels.backGesture.codec.encodeMethodCall(MethodCall(method, arguments)),
            (_) {},
          );
      await send('startBackGesture', {
        'touchOffset': [5.0, 300.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await send('commitBackGesture');
      await settle();
    }

    await tester.tapOn(find.text('写周报'));
    expect(find.byType(SessionPage), findsOneWidget);
    expect(handles, isTrue);
    await back();
    expect(find.byType(SessionPage), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
    expect((exits, handles), (0, false));

    await tester.tapOn(find.text('写周报'));
    await swipeBack();
    expect(find.byType(SessionPage), findsNothing);

    await tester.tapOn(tab('设置'));
    await tester.tapOn(find.text('书房的 Mac'));
    await tester.scrollUntilVisible(find.text('移除此电脑'), 200, scrollable: find.byType(Scrollable).last);
    for (final leave in [back, swipeBack]) {
      await tester.tapOn(find.text('移除此电脑'));
      expect(find.byType(AlertDialog), findsOneWidget);
      await leave();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('移除此电脑'), findsOneWidget);
    }
    await back();
    expect(exits, 0);
    await back();
    expect(exits, 1);
  });

  testWidgets('首页用 GlobalKey 换到另一个位置，上面盖着别的页也一样，滚动位置、页签和展开的内容不变', (tester) async {
    final desk = await start(tester);
    desk.sessions = [for (var i = 0; i < 40; i++) session('a$i', title: '任务 $i', updatedAt: 1000 - i)];
    final computers = await launch(tester, [desk]);
    await tester.show(find.text('任务 0'));

    final aside = ValueNotifier(false);
    addTearDown(aside.dispose);
    final home = HomePage(computers, key: GlobalKey());
    final navigator = GlobalKey<NavigatorState>();
    Widget slot({required bool left}) => ValueListenableBuilder(
      valueListenable: aside,
      builder: (_, value, _) => value == left ? home : const SizedBox(),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: tenonTheme(computers.appearance, Brightness.light),
        localizationsDelegates: const [Strings.delegate, ...GlobalMaterialLocalizations.delegates],
        supportedLocales: Strings.supportedLocales,
        home: Row(
          children: [
            ValueListenableBuilder(
              valueListenable: aside,
              builder: (_, value, _) => SizedBox(width: value ? 320 : 0, child: slot(left: true)),
            ),
            Expanded(
              child: Navigator(
                key: navigator,
                onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => slot(left: false)),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.tapOn(find.text('再显示 35 个'));
    await tester.drag(find.text('任务 5'), const Offset(0, -900));
    await tester.pump(const Duration(seconds: 1));
    double offset() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(SessionsPage, skipOffstage: false),
                matching: find.byType(Scrollable, skipOffstage: false),
              )
              .first,
        )
        .position
        .pixels;
    int? shown() => tester.widget<IndexedStack>(find.byType(IndexedStack, skipOffstage: false)).index;
    final before = offset();
    expect(before, greaterThan(500));
    await tester.tapOn(tab('设置'));

    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('上面的一页'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final state = tester.state(find.byType(HomePage, skipOffstage: false));
    for (final value in [true, false, true]) {
      aside.value = value;
      await tester.pump();
      expect(tester.state(find.byType(HomePage, skipOffstage: false)), same(state));
      expect((shown(), offset()), (2, before));
      expect(find.text('上面的一页'), findsOneWidget);
    }
    await tester.tapOn(tab('对话'));
    expect((shown(), offset()), (0, before));
    expect(find.text('再显示 35 个', skipOffstage: false), findsNothing);
  });

  testWidgets('旧版电脑只显示任务，不显示状态，提示升级', (tester) async {
    final desk = await start(tester);
    desk
      ..reportsActivity = false
      ..sessions = [session('a', title: '写周报', updatedAt: DateTime.now().millisecondsSinceEpoch)];
    await launch(tester, [desk]);

    await tester.show(find.text('写周报'));
    expect(find.text('1m'), findsOneWidget);
    expect(find.byType(StatusMark), findsNothing);
    expect(find.textContaining('版本太旧'), findsOneWidget);
    await tester.tapOn(tab('需要你'));
    expect(find.textContaining('版本太旧'), findsOneWidget);
    await tester.tapOn(tab('设置'));
    expect(find.textContaining('版本太旧'), findsOneWidget);
  });

  testWidgets('一台断线时提示并标出它的任务，另一台照常更新', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    desk
      ..sessions = [session('a', title: '查资料')]
      ..activities = [activity('a', status: ExecutionStatus.running)];
    other
      ..sessions = [session('b', title: '写周报')]
      ..activities = [activity('b', status: ExecutionStatus.running)];
    await launch(tester, [desk, other]);
    await tester.waitFor(() => mark('进行中').evaluate().length == 2);

    final address = desk.host.address;
    await tester.runAsync(() async {
      await desk.host.close();
      await desk.host.sockets.last.close();
    });
    await tester.show(find.text('离线'));
    // 断线的不再显示正在进行，写明是上次的状态。
    expect(mark('进行中'), findsOneWidget);
    expect(mark('上次同步时仍在进行，当前状态未知'), findsOneWidget);
    expect(find.textContaining('和 书房的 Mac 的连接断开了'), findsOneWidget);
    expect(find.textContaining('下面是上次同步的状态。'), findsOneWidget);
    other.push(activity('b', status: ExecutionStatus.completed));
    await tester.show(mark('未读'));
    expect(mark('进行中'), findsNothing);

    await tester.tapOn(tab('设置'));
    await tester.show(find.text('连接断开了，正在重连…'));
    expect(find.text('已连接 · 直连'), findsOneWidget);
    await tester.tapOn(find.text('书房的 Mac'));
    await tester.show(find.textContaining('连不上这台电脑'));
    expect(find.text('连接断开了，正在重连…'), findsOneWidget);
    expect(find.text(address), findsOneWidget);
  });

  testWidgets('手机换了网络就确认连接，刚打开 App 时的当前网络不算', (tester) async {
    final desk = await start(tester)
      ..heartbeat = true;
    await launch(tester, [desk]);
    await tester.waitFor(() => desk.commands.isNotEmpty);
    await tester.pump(const Duration(seconds: 2));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(desk.pings, 0);
    phoneNetwork.success(['mobile']);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.waitFor(() => desk.pings == 1);
  });

  testWidgets('设置里写明走直连还是 relay 和 relay 地址，不显示路由 ID，电脑离线时说明原因', (tester) async {
    final desk = await start(tester);
    final relay = (await tester.runAsync(FakeRelay.start))!..upstream = desk.host.address;
    addTearDown(relay.close);
    tester.usePhone();
    final computers = (await tester.runAsync(() async {
      final computers = await Computers.load();
      await computers.pair(desk.host.link(addresses: []) + relay.query);
      return computers;
    }))!;
    await tester.pumpWidget(TenonApp(computers));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      await tester.runAsync(desk.host.close);
    });
    await tester.tapOn(tab('设置'));
    await tester.show(find.text('已连接 · 经 relay'));
    await tester.tapOn(find.text('书房的 Mac'));
    await tester.show(find.text('relay：${relay.route.url}'));
    expect(find.text('已连接 · 经 relay'), findsOneWidget);
    expect(find.textContaining('rt-'), findsNothing);

    relay.upstream = null;
    await tester.runAsync(relay.drop);
    await tester.show(find.textContaining('这台电脑不在线'));
    await tester.tapOn(find.byTooltip('返回'));
    await tester.tapOn(tab('对话'));
    await tester.show(find.textContaining('这台电脑不在线'));
  });

  testWidgets('两台电脑各自带中继地址和档位，一台重连不影响另一台', (tester) async {
    final b = await start(tester, name: 'B')
      ..relayTier = RelayTier.ordinary;
    final c = await start(tester, name: 'C')
      ..relayTier = RelayTier.full;
    final shared = (await tester.runAsync(FakeRelay.start))!..upstream = b.host.address;
    final own = (await tester.runAsync(FakeRelay.start))!..upstream = c.host.address;
    addTearDown(shared.close);
    addTearDown(own.close);
    b.invite = b.host.link(addresses: []) + shared.query;
    c.invite = c.host.link(addresses: []) + own.query;
    final computers = await launch(tester, [b, c]);
    await tester.waitFor(() => computers.all.every((computer) => computer.live));
    final first = computers.all.singleWhere((computer) => computer.host.name == 'B');
    final second = computers.all.singleWhere((computer) => computer.host.name == 'C');
    expect(first.host.relay!.url, shared.route.url);
    expect(second.host.relay!.url, own.route.url);
    expect(first.client.ordinary, isTrue);
    expect(second.client.relayTier, RelayTier.full);
    final connections = own.clients;
    final previous = shared.sockets.last;
    await tester.runAsync(shared.drop);
    await tester.waitFor(() => shared.sockets.last != previous && first.live);
    expect(first.client.ordinary, isTrue);
    expect(second.live, isTrue);
    expect(own.clients, connections);
  });

  testWidgets('普通中转显示文字范围，完整中转仍可访问工具图片', (tester) async {
    final desk = await start(tester)
      ..relayTier = RelayTier.ordinary;
    final relay = (await tester.runAsync(FakeRelay.start))!..upstream = desk.host.address;
    addTearDown(relay.close);
    desk.invite = desk.host.link(addresses: []) + relay.query;
    final computers = await launch(tester, [desk]);
    await tester.tapOn(tab('设置'));
    await tester.show(find.textContaining('普通中转，限文字和工具摘要'));
    final computer = computers.all.single;
    expect(computer.conversation('s').images.supported, isFalse);
    expect(desk.commands.whereType<ListPlugins>(), isEmpty);
    desk.relayTier = RelayTier.full;
    await tester.runAsync(relay.drop);
    await tester.show(find.text('已连接 · 完整中转'));
    expect(computer.conversation('s').images.supported, isTrue);
  });

  testWidgets('移除电脑要确认，移除最后一台后进配对页', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    desk.sessions = [session('a', title: '查资料')];
    other.sessions = [session('b', title: '写周报')];
    final computers = await launch(tester, [desk, other]);
    await tester.show(find.text('写周报'));

    await tester.tapOn(tab('设置'));
    await tester.tapOn(find.text('书房的 Mac'));
    await tester.tapOn(find.text('移除此电脑'));
    expect(find.textContaining('未发送草稿会被清除'), findsOneWidget);
    expect(find.textContaining('撤销访问权限'), findsOneWidget);
    await tester.tapOn(find.text('取消'));
    expect(computers.all, hasLength(2));

    await tester.tapOn(find.text('移除此电脑'));
    await tester.tapOn(find.text('移除'));
    expect(computers.all.single.host.name, '客厅的 Mac');
    await tester.tapOn(tab('对话'));
    expect(find.text('写周报'), findsOneWidget);
    expect(find.text('查资料'), findsNothing);

    await tester.tapOn(tab('设置'));
    await tester.tapOn(find.text('添加电脑'));
    expect(find.text('添加电脑'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    await tester.tapOn(find.text('客厅的 Mac'));
    await tester.tapOn(find.text('移除此电脑'));
    await tester.tapOn(find.text('移除'));
    expect(find.text('添加电脑'), findsOneWidget);
    expect(find.byType(TabDock), findsNothing);
  });
}
