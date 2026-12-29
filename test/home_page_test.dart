import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/home_page.dart';
import 'package:tenon_mobile/ui/needs_you_row.dart';
import 'package:tenon_mobile/ui/pair_page.dart';
import 'package:tenon_mobile/ui/section.dart';
import 'package:tenon_mobile/ui/session_list_page.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/sessions_page.dart';
import 'package:tenon_mobile/ui/settings_page.dart';
import 'package:tenon_mobile/ui/task_row.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/tall_row.dart';
import 'package:tenon_mobile/ui/item_rows.dart' show Spinner;
import 'package:tenon_mobile/ui/usage_page.dart';
import 'package:tenon_mobile/ui/wall.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'fake_desk.dart';
import 'fake_relay.dart';
import 'fake_webview.dart';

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

  testWidgets('“需要你”是所有电脑上等用户处理的对话数，一个对话有几件也只算一个，从那里直接处理子 Agent 的事，也能进它的会话', (tester) async {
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

    await tester.tapOn(find.text('按状态'));
    await tester.show(find.text('需要你 2'));
    expect(find.byType(NeedsYouRow), findsNWidgets(2));
    expect(find.text('2 件需要你'), findsOneWidget);
    expect(find.text('客厅的 Mac'), findsOneWidget);
    expect(need('写周报'), findsOneWidget);

    await tester.tapOn(need('查资料'));
    await tester.show(find.text('本次允许'));
    expect(find.byTooltip('返回'), findsNothing);
    await tester.tapOn(find.text('打开对话'));
    await tester.show(find.text('本次允许'));
    expect(find.byType(HomePage), findsNothing);
    expect(find.byType(TextField), findsNothing);

    // 从待办直达时，底部返回到上级，再退一次应回到待办，不再打开子 Agent。
    desk.push(activity('child'));
    await tester.tapOn(find.text('返回'));
    await tester.show(find.byType(TextField));
    expect(find.text('查资料'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    await tester.show(find.text('需要你 1'));
    expect(need('查资料'), findsNothing);

    other.push(activity('b'));
    await tester.waitFor(() => find.byType(NeedsYouRow).evaluate().isEmpty);
    expect(find.textContaining('需要你'), findsNothing);
  });

  testWidgets('进出设置和会话后，滚动位置不变', (tester) async {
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

    await tester.tapOn(find.byTooltip('设置'));
    expect(find.text('1.2.3 (4)'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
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

    await tester.tapOn(find.byTooltip('设置'));
    await tester.tapOn(find.text('书房的 Mac'));
    await tester.scrollUntilVisible(find.text('移除此电脑'), 200, scrollable: find.byType(Scrollable).last);
    for (final leave in [back, swipeBack]) {
      await tester.tapOn(find.text('移除此电脑'));
      expect(find.byType(Dialog), findsOneWidget);
      await leave();
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('移除此电脑'), findsOneWidget);
    }
    await back();
    expect(find.byType(SettingsPage), findsOneWidget);
    await back();
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
    expect((exits, handles), (0, false));
    await back();
    expect(exits, 1);
  });

  testWidgets('首页用 GlobalKey 换到另一个位置，上面盖着别的页也一样，滚动位置和展开的内容不变', (tester) async {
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
    final before = offset();
    expect(before, greaterThan(500));

    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('上面的一页'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final state = tester.state(find.byType(SessionsPage, skipOffstage: false));
    for (final value in [true, false, true]) {
      aside.value = value;
      await tester.pump();
      expect(tester.state(find.byType(SessionsPage, skipOffstage: false)), same(state));
      expect(offset(), before);
      expect(find.text('上面的一页'), findsOneWidget);
    }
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
    await tester.tapOn(find.byTooltip('设置'));
    expect(find.textContaining('版本太旧'), findsOneWidget);
  });

  testWidgets('一台断线时提示并标出它的任务，另一台照常更新', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    desk
      ..sessions = [session('a', title: '查资料', updatedAt: DateTime.now().millisecondsSinceEpoch)]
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
    await tester.show(find.text('正在连接'));
    expect(mark('进行中'), findsNWidgets(2));
    expect(find.byType(Spinner), findsOneWidget);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    expect(TickerMode.valuesOf(tester.element(find.byType(Spinner))).enabled, isFalse);
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    await tester.pump();
    expect(find.text('离线'), findsNothing);
    await tester.waitOffline();
    await tester.show(find.text('离线'));
    // 断线的不再显示正在进行，写明是上次的状态。
    expect(mark('进行中'), findsOneWidget);
    expect(mark('上次同步时仍在进行，当前状态未知'), findsOneWidget);
    expect(find.textContaining('和 书房的 Mac 的连接断开了'), findsNothing);
    expect(find.textContaining('下面是上次同步的状态。'), findsNothing);
    await tester.tapOn(find.text('按状态'));
    expect(find.text('离线'), findsNothing);
    expect(find.text('正在连接'), findsNothing);
    expect(mark('上次同步时仍在进行，当前状态未知'), findsOneWidget);
    expect(tester.widgetList<TallRow>(find.byType(TallRow)).singleWhere((row) => row.name == '查资料').dim, isFalse);
    await tester.tapOn(find.text('按项目'));
    other.push(activity('b', status: ExecutionStatus.completed));
    await tester.show(mark('未读'));
    expect(mark('进行中'), findsNothing);

    await tester.tapOn(find.byTooltip('设置'));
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
    await tester.tapOn(find.byTooltip('设置'));
    await tester.show(find.text('已连接 · 经中继'));
    await tester.tapOn(find.text('书房的 Mac'));
    await tester.show(find.text('中继：${relay.route.url}'));
    expect(find.text('已连接 · 经中继'), findsOneWidget);
    expect(find.textContaining('rt-'), findsNothing);

    relay.upstream = null;
    await tester.runAsync(relay.drop);
    await tester.show(find.textContaining('这台电脑不在线'));
    await tester.tapOn(find.byTooltip('返回'));
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.textContaining('这台电脑不在线'), findsNothing);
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

  testWidgets('基础中继显示文字范围，完整中继仍可访问工具图片', (tester) async {
    final desk = await start(tester)
      ..relayTier = RelayTier.ordinary;
    final relay = (await tester.runAsync(FakeRelay.start))!..upstream = desk.host.address;
    addTearDown(relay.close);
    desk.invite = desk.host.link(addresses: []) + relay.query;
    final computers = await launch(tester, [desk]);
    await tester.tapOn(find.byTooltip('设置'));
    await tester.show(find.textContaining('基础中继，限文字和工具摘要'));
    final computer = computers.all.single;
    expect(computer.conversation('s').images.supported, isFalse);
    expect(desk.commands.whereType<ListPlugins>(), isEmpty);
    desk.relayTier = RelayTier.full;
    await tester.runAsync(relay.drop);
    await tester.show(find.text('已连接 · 完整中继'));
    expect(computer.conversation('s').images.supported, isTrue);
  });

  testWidgets('移除电脑要确认，移除最后一台后进配对页', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    desk.sessions = [session('a', title: '查资料')];
    other.sessions = [session('b', title: '写周报')];
    final computers = await launch(tester, [desk, other]);
    await tester.show(find.text('写周报'));

    await tester.tapOn(find.byTooltip('设置'));
    await tester.tapOn(find.text('书房的 Mac'));
    await tester.tapOn(find.text('移除此电脑'));
    expect(find.textContaining('未发送草稿会被清除'), findsOneWidget);
    expect(find.textContaining('撤销访问权限'), findsOneWidget);
    await tester.tapOn(find.text('取消'));
    expect(computers.all, hasLength(2));

    await tester.tapOn(find.text('移除此电脑'));
    await tester.tapOn(find.text('移除'));
    expect(computers.all.single.host.name, '客厅的 Mac');
    await tester.show(find.text('添加电脑'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.text('写周报'), findsOneWidget);
    expect(find.text('查资料'), findsNothing);

    await tester.tapOn(find.byTooltip('设置'));
    await tester.tapOn(find.text('添加电脑'));
    expect(find.text('添加电脑'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    await tester.tapOn(find.text('客厅的 Mac'));
    await tester.tapOn(find.text('移除此电脑'));
    await tester.tapOn(find.text('移除'));
    expect(find.text('添加电脑'), findsOneWidget);
    expect(find.byType(HomePage), findsNothing);
  });

  FakeWebView fakeWeb() {
    // 读过的网页会缓存在上一个测试的时钟里，下一个测试等不到。
    addTearDown(() => rootBundle.evict('assets/usage.html'));
    final web = FakeWebView();
    WebViewPlatform.instance = web;
    return web;
  }

  final picker = mark('显示哪台电脑');
  Finder inPicker(String text) => find.descendant(of: picker, matching: find.text(text));
  Finder inSheet(String text) => find.descendant(of: find.byType(BottomSheet), matching: find.text(text));
  final hidden = mark('没显示的电脑上有事需要你');
  Future<void> pick(WidgetTester tester, String name) async {
    await tester.tapOn(picker);
    await tester.tapOn(inSheet(name));
  }

  /// 电脑撤销了这台设备的配对。
  Future<void> revoke(WidgetTester tester, Computers computers, FakeDesk desk) async {
    desk.host.reject = ConnectionRejectReason.unknownClient;
    desk.cut();
    await tester.waitFor(() => computers.all.any((computer) => computer.status == ConnectionStatus.untrusted));
  }

  testWidgets('版本不兼容在电脑行说明，切到按状态后只在对话页提示', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('s', title: '写周报', updatedAt: DateTime.now().millisecondsSinceEpoch)];
    final computers = await launch(tester, [desk]);
    await tester.show(find.text('写周报'));
    desk.host.reject = ConnectionRejectReason.version;
    desk.cut();
    await tester.waitFor(() => computers.all.single.status == ConnectionStatus.incompatible);
    expect(find.text('版本不兼容'), findsOneWidget);
    expect(find.byType(Spinner), findsNothing);
    await tester.tapOn(find.text('按状态'));
    expect(find.text('版本不兼容'), findsNothing);
    await tester.tapOn(find.text('写周报'));
    expect(find.textContaining('不兼容'), findsOneWidget);
  });

  testWidgets('配对失效后不再转圈，提示里能重新配对或移除，选电脑的菜单里也能处理和添加电脑', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    final computers = await launch(tester, [desk, other]);
    await revoke(tester, computers, other);
    expect(find.textContaining('客厅的 Mac 已不再信任这台设备'), findsNothing);
    await tester.tapOn(find.text('需重新配对'));
    expect(find.text('反馈'), findsNothing);
    await tester.tapOn(find.text('重新配对'));
    expect(find.byType(PairPage), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));

    await tester.tapOn(picker);
    await tester.tapOn(inSheet('添加电脑'));
    expect(find.byType(PairPage), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));

    // 点菜单里失效的那台问怎么处理，点外面不动它。
    await pick(tester, '客厅的 Mac');
    expect(find.text('客厅的 Mac 的配对已失效'), findsOneWidget);
    final buttons = find.descendant(of: find.byType(Dialog), matching: find.byType(FilledButton));
    expect(tester.getTopLeft(buttons.first).dy, tester.getTopLeft(buttons.last).dy);
    await tester.tapAt(const Offset(195, 20));
    await tester.pump(const Duration(seconds: 1));
    expect(computers.all, hasLength(2));
    await pick(tester, '客厅的 Mac');
    await tester.tapOn(find.descendant(of: find.byType(Dialog), matching: find.text('移除')));
    expect(computers.all.single.host.name, '书房的 Mac');

    await revoke(tester, computers, desk);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('还没有对话'), findsNothing);
    await tester.tapOn(find.text('需重新配对'));
    await tester.tapOn(find.descendant(of: find.byType(Dialog), matching: find.text('移除')));
    expect(computers.all, isEmpty);
    expect(find.byType(PairPage), findsOneWidget);
  });

  testWidgets('分栏时右栏正开着这台电脑的对话，移除后回到空白页', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    desk.sessions = [session('a', title: '写周报')];
    final computers = await launch(tester, [desk, other]);
    tester.view.physicalSize = const Size(1180 * 3, 820 * 3);
    await tester.tapOn(find.text('写周报'));
    expect(find.byType(SessionPage), findsOneWidget);
    await revoke(tester, computers, desk);
    await tester.tapOn(find.text('移除').first);
    await tester.tapOn(find.descendant(of: find.byType(Dialog), matching: find.text('移除')));
    expect(computers.all.single.host.name, '客厅的 Mac');
    expect(find.byType(SessionPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶上左边是选电脑，默认“全部”，只有一台时也能点开；右边是搜索、用量和设置，都能打开并返回', (tester) async {
    final web = fakeWeb();
    final desk = await start(tester);
    desk.sessions = [session('a', title: '写周报')];
    await launch(tester, [desk]);
    await tester.show(find.text('写周报'));
    expect(inPicker('全部'), findsOneWidget);
    expect(hidden, findsNothing);
    final buttons = [picker, find.byTooltip('搜索'), find.byTooltip('用量'), find.byTooltip('设置')];
    for (final button in buttons) {
      expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
      expect(tester.getSize(button).width, greaterThanOrEqualTo(44));
    }
    final lefts = [for (final button in buttons) tester.getTopLeft(button).dx];
    expect(lefts, [...lefts]..sort());
    expect(tester.getBottomLeft(picker).dy, lessThanOrEqualTo(tester.getTopLeft(find.text('按项目')).dy));

    await tester.tapOn(picker);
    expect(inSheet('全部'), findsOneWidget);
    expect(inSheet('已连接 · 直连'), findsOneWidget);
    await tester.tapOn(inSheet('书房的 Mac'));
    expect(inPicker('书房的 Mac'), findsOneWidget);
    expect(find.text('书房的 Mac'), findsNWidgets(2));
    expect(find.byTooltip('在 书房的 Mac 上添加项目'), findsOneWidget);
    await pick(tester, '全部');
    expect(inPicker('全部'), findsOneWidget);

    await tester.tapOn(find.byTooltip('搜索'));
    expect(find.byType(SessionListPage), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.byType(SessionListPage), findsNothing);
    await tester.tapOn(find.byTooltip('设置'));
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text('用量'), findsNothing);
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.byType(SettingsPage), findsNothing);
    await tester.tapOn(find.byTooltip('用量'));
    expect(find.byType(UsagePage), findsOneWidget);
    // 网页里自己有返回。
    await tester.waitFor(() => find.byType(CircularProgressIndicator).evaluate().isEmpty);
    web.send({'type': 'close'});
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(UsagePage), findsNothing);
    expect(find.text('写周报'), findsOneWidget);
  });

  testWidgets('选一台后，对话、需要你、搜索、已归档、新建和用量只剩那一台，设置里仍是全部', (tester) async {
    final web = fakeWeb();
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    desk
      ..sessions = [
        session('a', title: '写周报'),
        session('x', title: '旧方案', more: {'archived': true}),
      ]
      ..activities = [activity('a', waiting: 1)];
    other
      ..sessions = [
        session('b', title: '订机票'),
        session('y', title: '旧报价', more: {'archived': true}),
      ]
      ..activities = [activity('b', waiting: 1)];
    final computers = await launch(tester, [desk, other]);
    computers.all.first.newTask.text.text = '写到一半';
    await tester.show(find.text('2 件需要你'));
    expect(hidden, findsNothing);

    await pick(tester, '客厅的 Mac');
    expect(find.text('订机票'), findsOneWidget);
    expect(find.text('写周报'), findsNothing);
    expect(find.text('书房的 Mac'), findsNothing);
    // 电脑那一行仍写名字，不写“项目”。
    expect(find.text('客厅的 Mac'), findsNWidgets(2));
    expect(find.text('项目'), findsNothing);
    await tester.tapOn(find.text('1 件需要你'));
    expect(find.byType(NeedsYouRow), findsOneWidget);
    expect(need('订机票'), findsOneWidget);
    await tester.tapOn(find.text('按状态'));
    expect(find.text('需要你 1'), findsOneWidget);
    expect(find.text('写周报'), findsNothing);

    // 没显示的照常连接，它的待办标在胶囊和菜单里那一台后面。
    expect(computers.all.every((computer) => computer.live), isTrue);
    expect(hidden, findsOneWidget);
    await tester.tapOn(picker);
    final waits = find.descendant(of: find.byType(BottomSheet), matching: find.text('1 件需要你'));
    expect(waits, findsOneWidget);
    expect(
      find.descendant(
        of: find.ancestor(of: waits, matching: find.byType(InkWell)).first,
        matching: find.text('书房的 Mac'),
      ),
      findsOneWidget,
    );
    desk.push(activity('a'));
    await tester.waitFor(() => waits.evaluate().isEmpty);
    await tester.tapOn(inSheet('客厅的 Mac'));
    expect(hidden, findsNothing);
    desk.push(activity('a', waiting: 1));
    await tester.show(hidden);

    await tester.tapOn(find.byTooltip('搜索'));
    expect(find.text('订机票'), findsOneWidget);
    expect(find.text('写周报'), findsNothing);
    await tester.tapOn(find.byTooltip('返回'));

    await tester.tapOn(find.text('已归档'));
    await tester.show(find.text('旧报价'));
    expect(find.text('旧方案'), findsNothing);
    await tester.tapOn(find.byTooltip('返回'));

    await tester.tapOn(find.byTooltip('新对话'));
    expect(find.text('客厅的 Mac'), findsOneWidget);
    expect(find.text('写到一半'), findsNothing);
    await tester.tapOn(find.byTooltip('返回'));

    await tester.tapOn(find.byTooltip('用量'));
    await tester.waitFor(() => find.byType(CircularProgressIndicator).evaluate().isEmpty);
    web
      ..send({'type': 'loaded'})
      ..send({'type': 'ready'});
    await tester.pump();
    final hosts = web.posts.lastWhere((post) => post['type'] == 'hosts')['hosts']! as List;
    expect([for (final host in hosts) (host as Map)['name']], ['客厅的 Mac']);
    web.send({'type': 'close'});
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.tapOn(find.byTooltip('设置'));
    expect(find.text('书房的 Mac'), findsOneWidget);
    expect(find.text('客厅的 Mac'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));

    // 回到“全部”，写到一半的还在。
    await pick(tester, '全部');
    expect(find.text('写周报'), findsOneWidget);
    await tester.tapOn(find.byTooltip('新对话'));
    expect(find.text('写到一半'), findsOneWidget);
    expect(find.text('书房的 Mac'), findsOneWidget);
  });

  testWidgets('选中的电脑重启后还在，离线时仍选中并提示，已打开的对话不受切换影响，移除后回到“全部”', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    desk.sessions = [session('a', title: '写周报')];
    other.sessions = [session('b', title: '订机票')];
    final computers = await launch(tester, [desk, other]);
    await tester.show(find.text('写周报'));
    await tester.tapOn(find.text('写周报'));
    computers.view.computer = computers.all.last.host.id;
    await tester.pump();
    expect(find.byType(SessionPage), findsOneWidget);
    expect(find.text('写周报'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    expect(inPicker('客厅的 Mac'), findsOneWidget);
    expect(find.text('写周报'), findsNothing);

    // 等这台连好再断开。
    await tester.show(find.text('订机票'));
    other.cut();
    await tester.show(find.text('正在连接'));
    expect(inPicker('客厅的 Mac'), findsOneWidget);
    expect(find.text('订机票'), findsOneWidget);
    expect(find.text('写周报'), findsNothing);

    // 放在断线之后：重新加载会多出一条连接，cut 断开的是最近一条。
    final again = (await tester.runAsync(Computers.load))!;
    expect(again.picked!.host.name, '客厅的 Mac');
    again.dispose();

    await tester.runAsync(() => computers.remove(computers.picked!));
    await tester.pump();
    expect(inPicker('全部'), findsOneWidget);
    expect(find.text('写周报'), findsOneWidget);
    final saved = (await tester.runAsync(Computers.load))!;
    expect(saved.view.computer, isNull);
    saved.dispose();
  });

  testWidgets('320 宽加两倍字号、电脑名很长时，先省略电脑名，三个图标完整显示', (tester) async {
    const long = '放在书房里的那台名字特别特别长的工作站';
    final desk = await start(tester, name: long);
    final other = await start(tester, name: '客厅的 Mac');
    desk.sessions = [session('a', title: '写周报')];
    other
      ..sessions = [session('b', title: '订机票')]
      ..activities = [activity('b', waiting: 1)];
    await launch(tester, [desk, other]);
    tester.view.physicalSize = const Size(320 * 3, 568 * 3);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pump();
    await pick(tester, long);
    await tester.show(hidden);
    var left = tester.getRect(picker).right;
    for (final label in ['搜索', '用量', '设置']) {
      final button = tester.getRect(find.byTooltip(label));
      expect(button.left, greaterThanOrEqualTo(left));
      expect(button.width, greaterThanOrEqualTo(44));
      expect(button.height, greaterThanOrEqualTo(44));
      left = button.right;
    }
    expect(left, lessThanOrEqualTo(320));
    expect(tester.renderObject<RenderParagraph>(inPicker(long)).didExceedMaxLines, isTrue);
    // 溢出会作为异常让测试失败。
    await tester.tapOn(picker);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页两种视图都在同一层背景上：没有压印，图片上垫一层半透明底，胶囊和分隔线用背景上的那一组', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [domo('agent', title: '管家'), session('a', title: '写周报')];
    final folder = Directory.systemTemp.createTempSync('tenon-home');
    addTearDown(() => folder.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
    final computers = await launch(tester, [desk]);
    await tester.show(find.text('写周报'));
    TenonColors colors() => tester.element(find.text('管家')).colors;
    Iterable<WallPainter> walls() =>
        tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map((paint) => paint.painter).whereType();
    for (final view in ['按项目', '按状态']) {
      await tester.tapOn(find.text(view));
      expect(colors().joint, isNotNull);
      expect(walls().single.joint, isNull);
      expect(find.byType(Section), findsNothing);
      expect(
        tester.widgetList<Divider>(find.byType(Divider)).map((line) => line.color),
        everyElement(colors()['wall.line']),
      );
      final capsule = tester.widget<Container>(find.descendant(of: picker, matching: find.byType(Container)));
      expect((capsule.decoration! as BoxDecoration).color, colors()['wall.field']);
    }

    await tester.runAsync(() => computers.appearance.useImage(pixel));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(walls(), isEmpty);
    expect(
      find.ancestor(
        of: find.text('管家'),
        matching: find.byWidgetPredicate((widget) => widget is ColoredBox && widget.color == colors().glass),
      ),
      findsOneWidget,
    );
  });
}
