import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/new_task.dart';
import 'package:tenon_mobile/ui/app_shell.dart';
import 'package:tenon_mobile/ui/appearance_page.dart';
import 'package:tenon_mobile/ui/composer.dart';
import 'package:tenon_mobile/ui/computer_settings_page.dart';
import 'package:tenon_mobile/ui/domo_tasks_page.dart';
import 'package:tenon_mobile/ui/home_page.dart';
import 'package:tenon_mobile/ui/needs_you_row.dart';
import 'package:tenon_mobile/ui/new_task_page.dart';
import 'package:tenon_mobile/ui/partner_page.dart';
import 'package:tenon_mobile/ui/rail.dart';
import 'package:tenon_mobile/ui/reply_card.dart';
import 'package:tenon_mobile/ui/session_list_page.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/sessions_page.dart';
import 'package:tenon_mobile/ui/settings_page.dart';
import 'package:tenon_mobile/ui/tall_row.dart';
import 'package:tenon_mobile/ui/task_row.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_mobile/ui/usage_page.dart';
import 'package:tenon_mobile/ui/wall.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'fake_desk.dart';
import 'fake_webview.dart';
import 'items.dart';

const _landscape = Size(1180, 820);
const _portrait = Size(820, 1180);

const _hint = '选一个对话，或者新建一个';

extension on WidgetTester {
  Future<void> resize(Size size) async {
    view.physicalSize = size * 3;
    await pump();
    await pump();
  }

  double offsetIn(Type type) =>
      state<ScrollableState>(find.descendant(of: find.byType(type), matching: find.byType(Scrollable)).first)
          .position
          .pixels;
}

/// 图标栏上的一项。
Finder _entry(String label) => find.descendant(of: find.byType(Rail), matching: find.byTooltip(label));

Finder _inList(String text) => find.descendant(of: find.byType(SessionsPage), matching: find.text(text));

Finder _inChat(String text) => find.descendant(of: find.byType(SessionPage), matching: find.text(text));

String _plain(Element element) => switch (element.widget) {
  Text(:final data, :final textSpan) => data ?? textSpan!.toPlainText(),
  final other => throw StateError('$other'),
};

final _input = find.descendant(of: find.byType(SessionPage), matching: find.byType(TextField));

/// 左栏里标成正在看的行。
Finder _selected(WidgetTester tester, {Type in_ = SessionsPage}) => find.descendant(
  of: find.byType(in_),
  matching: find.byWidgetPredicate((widget) => widget is RowFrame && widget.selected),
);

void main() {
  Future<FakeDesk> start(WidgetTester tester) async => (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start();
  }))!;

  Future<Computers> launch(WidgetTester tester, FakeDesk desk, {Size size = _landscape}) async {
    tester.usePhone();
    tester.view.physicalSize = size * 3;
    final computers = await tester.pairWith([desk]);
    await tester.pumpWidget(TenonApp(computers));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      await tester.runAsync(desk.host.close);
    });
    await tester.waitFor(() => computers.all.single.sessions != null);
    await tester.pump();
    return computers;
  }

  FakeWebView fakeWeb() {
    // 读过的网页会缓存在上一个测试的时钟里，下一个测试等不到。
    addTearDown(() => rootBundle.evict('assets/usage.html'));
    final web = FakeWebView();
    WebViewPlatform.instance = web;
    return web;
  }

  /// 记下退出 App 的次数。
  List<void> countExits(WidgetTester tester) {
    final exits = <void>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') exits.add(null);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    return exits;
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  List<SessionItem> long(String name) => [
    for (var i = 0; i < 40; i++) agent('$name$i', '$name 第 $i 段', status: ItemStatus.completed),
  ];

  testWidgets('正文和输入区随字号居中，留白能滚动，手机保留左右各 10', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [session('s', title: '写周报')]
      ..items['s'] = [for (var i = 0; i < 20; i++) agent('msg$i', '第 $i 段' * 30, status: ItemStatus.completed)];
    final computers = await launch(tester, desk, size: const Size(1600, 900));
    await tester.tapOn(_inList('写周报'));
    await tester.show(find.text('第 19 段' * 30));

    void check(Type type, double width, double center) {
      final rect = tester.getRect(find.byType(type).last);
      expect(rect.width, closeTo(width, 0.01));
      expect(rect.center.dx, closeTo(center, 0.01));
    }

    for (final type in [ReplyCard, Composer]) {
      check(type, 15 * 53.15, 960);
    }
    check(TimelineView, 1280, 960);
    final last = find.text('第 19 段' * 30);
    final before = tester.getTopLeft(last).dy;
    await tester.dragFrom(const Offset(360, 300), const Offset(0, 360));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(last).dy, greaterThan(before));

    computers.appearance.step = TextStep.large;
    await tester.pumpAndSettle();
    for (final type in [ReplyCard, Composer]) {
      check(type, 17 * 53.15, 960);
    }
    await tester.tapOn(_entry('新对话'));
    check(Composer, 17 * 53.15, 960);
    await tester.tapOn(_entry('设置'));
    final settings = find.descendant(of: find.byType(AppearancePage), matching: find.byType(ListView));
    expect(tester.getRect(settings).width, 768);
    expect(tester.getCenter(settings).dx, 960);
    await tester.tapOn(_entry('对话'));
    await tester.resize(const Size(390, 844));
    check(Composer, 370, 195);
    await back(tester);
    for (final type in [ReplyCard, Composer]) {
      check(type, 370, 195);
    }
  });

  Future<void> shortcut(WidgetTester tester, LogicalKeyboardKey key, {bool apple = false}) async {
    final modifier = apple ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('分栏快捷键在输入框里可用，左右栏的菜单打开时暂停', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('s', title: '写周报')];
    await launch(tester, desk);
    await tester.tapOn(_inList('写周报'));
    await tester.enterText(_input, '草稿');
    await shortcut(tester, LogicalKeyboardKey.keyB);
    expect(find.byType(SessionsPage), findsNothing);
    await shortcut(tester, LogicalKeyboardKey.keyK);
    expect(find.byType(SessionListPage), findsOneWidget);
    expect(_inChat('草稿'), findsOneWidget);
    final search = find.descendant(of: find.byType(SessionListPage), matching: find.byType(TextField));
    await tester.enterText(search, '周报');
    await tester.showKeyboard(_input);
    await shortcut(tester, LogicalKeyboardKey.keyK);
    expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
    expect(tester.widget<TextField>(search).controller!.text, '周报');
    await shortcut(tester, LogicalKeyboardKey.bracketLeft);
    expect(find.byType(SessionListPage), findsNothing);

    for (final cover in [
      () => tester.longPress(_inList('写周报')),
      () async =>
          unawaited(showModalBottomSheet<void>(context: tester.element(_input), builder: (_) => const Text('盖着'))),
    ]) {
      await cover();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await shortcut(tester, LogicalKeyboardKey.keyN);
      expect(find.byType(NewTaskPage, skipOffstage: false), findsNothing);
      expect(find.byType(BottomSheet), findsOneWidget);
      await back(tester);
    }
    await shortcut(tester, LogicalKeyboardKey.keyN);
    expect(find.byType(NewTaskPage), findsOneWidget);
    await shortcut(tester, LogicalKeyboardKey.comma);
    expect(find.byType(AppearancePage), findsOneWidget);
    await shortcut(tester, LogicalKeyboardKey.bracketLeft);
    expect(find.byType(NewTaskPage), findsOneWidget);
  });

  testWidgets('网页面板聚焦时按 Ctrl+N 不打开新建页', (tester) async {
    fakeWeb().focus = true;
    await launch(tester, await start(tester));
    await tester.tapOn(_entry('用量'));
    await tester.waitFor(() => find.byType(CircularProgressIndicator).evaluate().isEmpty);
    await tester.pump();
    await shortcut(tester, LogicalKeyboardKey.keyN);
    expect(find.byType(UsagePage), findsOneWidget);
    expect(find.byType(NewTaskPage), findsNothing);
  });

  testWidgets('iPad 单列用 ⌘ 新建和返回，Ctrl 不生效', (tester) async {
    await launch(tester, await start(tester), size: _portrait);
    await shortcut(tester, LogicalKeyboardKey.keyN);
    expect(find.byType(NewTaskPage), findsNothing);
    await shortcut(tester, LogicalKeyboardKey.keyN, apple: true);
    expect(find.byType(NewTaskPage), findsOneWidget);
    await shortcut(tester, LogicalKeyboardKey.bracketLeft, apple: true);
    expect(find.byType(HomePage), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('右键和触屏长按同一对话，菜单项一致，都不打开对话', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('s', title: '写周报')];
    await launch(tester, desk);
    final row = _inList('写周报');
    Future<List<String>> menu() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(SessionPage), findsNothing);
      return find.descendant(of: find.byType(BottomSheet), matching: find.byType(Text)).evaluate().map(_plain).toList();
    }

    await tester.longPress(row);
    final items = await menu();
    await back(tester);
    await tester.tap(row, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    expect(await menu(), items);
  });

  testWidgets('宽大于高，且宽至少 760、高至少 480 才分栏，键盘弹出不改变', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('s', title: '写周报')];
    await launch(tester, desk);
    for (final (size, split) in [
      (_landscape, true),
      (_portrait, false),
      (const Size(760, 480), true),
      (const Size(759, 600), false),
      (const Size(760, 479), false),
      (const Size(800, 800), false),
      (const Size(844, 390), false),
    ]) {
      await tester.resize(size);
      expect(find.byType(Rail), split ? findsOneWidget : findsNothing, reason: '$size');
      expect(find.text(_hint), split ? findsOneWidget : findsNothing, reason: '$size');
    }
    addTearDown(tester.view.resetViewInsets);
    for (final (size, split) in [(const Size(1024, 600), true), (_portrait, false)]) {
      await tester.resize(size);
      tester.view.viewInsets = const FakeViewPadding(bottom: 400 * 3);
      await tester.pump();
      expect(find.byType(Rail), split ? findsOneWidget : findsNothing, reason: '$size，键盘弹出');
      tester.view.resetViewInsets();
    }
  });

  testWidgets('左栏固定 320，图标栏都能点中，顶上只有选电脑和搜索；侧栏收起后重启仍收起，展开时位置不变', (tester) async {
    final desk = await start(tester);
    desk.sessions = [for (var i = 0; i < 40; i++) session('a$i', title: '任务 $i', updatedAt: 1000 - i)];
    final computers = await launch(tester, desk);
    Rect hint() => tester.getRect(find.ancestor(of: find.text(_hint), matching: find.byType(Scaffold)));
    expect(hint().left, 320);
    var top = 0.0;
    for (final label in ['新对话', '对话', '用量', '设置']) {
      final rect = tester.getRect(_entry(label));
      expect(rect.width, greaterThanOrEqualTo(44));
      expect(rect.height, greaterThanOrEqualTo(44));
      expect(rect.top, greaterThanOrEqualTo(top));
      top = rect.bottom;
    }
    expect(top, greaterThan(760));
    expect(find.byTooltip('搜索'), findsOneWidget);
    for (final label in ['新对话', '用量', '设置']) {
      expect(find.byTooltip(label), findsOneWidget);
    }

    await tester.tapOn(find.text('再显示 35 个'));
    await tester.drag(_inList('任务 5'), const Offset(0, -700));
    await tester.pump(const Duration(seconds: 1));
    final before = tester.offsetIn(SessionsPage);
    expect(before, greaterThan(400));
    await tester.tapOn(_entry('对话'));
    expect(find.byType(SessionsPage), findsNothing);
    expect(hint().left, Rail.width);

    final again = (await tester.runAsync(Computers.load))!;
    expect(again.view.sidebar, isFalse);
    again.dispose();

    await tester.tapOn(_entry('对话'));
    expect(hint().left, 320);
    expect(tester.offsetIn(SessionsPage), before);
    expect(computers.view.sidebar, isTrue);
  });

  testWidgets('点列表换掉右栏的对话，列表不动并标出正在看的；子 Agent 和 Domo 的任务页在右栏里进出', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        for (var i = 0; i < 30; i++) session('a$i', title: '任务 $i', updatedAt: 1000 - i),
        session('child', title: '核对', parent: 'a20'),
      ]
      ..items['a20'] = [
        const SubagentItem(id: 'one', turnId: 't', status: ItemStatus.running, task: '核对侧边栏', childSessionId: 'child'),
      ]
      ..items['child'] = [agent('r', '没有溢出', status: ItemStatus.completed)];
    await launch(tester, desk);
    await tester.tapOn(find.text('再显示 25 个'));
    await tester.drag(_inList('任务 5'), const Offset(0, -700));
    await tester.pump(const Duration(seconds: 1));
    final before = tester.offsetIn(SessionsPage);

    await tester.tapOn(_inList('任务 19'));
    expect(_inChat('任务 19'), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);
    await tester.tapOn(_inList('任务 20'));
    expect(_inChat('任务 20'), findsOneWidget);
    expect(find.byType(SessionPage, skipOffstage: false), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);
    expect(tester.offsetIn(SessionsPage), before);
    expect(find.descendant(of: _selected(tester), matching: find.text('任务 20')), findsOneWidget);

    await tester.tapOn(find.textContaining('核对侧边栏'));
    await tester.show(find.text('没有溢出'));
    expect(tester.getRect(find.byType(SessionPage)).left, 320);
    // 列表里没有子 Agent，标的是它所属的对话。
    expect(find.descendant(of: _selected(tester), matching: find.text('任务 20')), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.text('没有溢出'), findsNothing);
    expect(_inChat('任务 20'), findsOneWidget);
    expect(tester.offsetIn(SessionsPage), before);

    await tester.drag(find.byType(SessionsPage), const Offset(0, 2000));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapOn(_inList('管家'));
    await tester.tapOn(find.byTooltip('委派的任务'));
    expect(tester.getRect(find.byType(DomoTasksPage)).left, 320);
    expect(find.descendant(of: _selected(tester), matching: find.text('管家')), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    expect(_inChat('管家'), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);
  });

  group('新建', () {
    Future<(NewTask, Completer<void>)> prepare(WidgetTester tester) async {
      final desk = await start(tester);
      final created = Completer<void>();
      desk
        ..runtimes = [runtime('claude')]
        ..sessions = [session('a', title: '写周报')]
        ..answer = (request) {
          if (request.command is SendTurn) {
            return Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running));
          }
          if (request.command is! CreateSession) return null;
          // 等测试放行再回复。
          unawaited(
            created.future.then((_) {
              final next = session('n', title: '新的一件');
              desk
                ..changeSessions([...desk.sessions, next])
                ..send(Response(requestId: request.requestId, result: next));
            }),
          );
          return const Pong();
        };
      final computers = await launch(tester, desk);
      await tester.tapOn(_inList('写周报'));
      await tester.tapOn(_entry('新对话'));
      expect(tester.getRect(find.byType(NewTaskPage)).left, 320);
      await tester.enterText(find.byType(TextField), '做一件事');
      await tester.waitFor(() => computers.all.single.newTask.ready);
      return (computers.all.single.newTask, created);
    }

    testWidgets('在右栏打开，可以返回刚才的对话；建好后右栏只剩新的对话', (tester) async {
      final (_, created) = await prepare(tester);
      await tester.tapOn(find.byTooltip('返回'));
      expect(_inChat('写周报'), findsOneWidget);
      await tester.tapOn(_entry('新对话'));
      expect(find.text('做一件事'), findsOneWidget);
      await tester.tapOn(find.byTooltip('发送'));
      created.complete();
      await tester.show(_inChat('新的一件'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(NewTaskPage, skipOffstage: false), findsNothing);
      expect(find.byType(SessionPage, skipOffstage: false), findsOneWidget);
      expect(find.byTooltip('返回'), findsNothing);
    });

    testWidgets('建好时正在看用量，不跳走，回来才进入', (tester) async {
      fakeWeb();
      final (task, created) = await prepare(tester);
      await tester.tapOn(find.byTooltip('发送'));
      await tester.tapOn(_entry('用量'));
      created.complete();
      await tester.waitFor(() => task.starting == null);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(UsagePage), findsOneWidget);
      await tester.tapOn(_entry('对话'));
      expect(_inChat('新的一件'), findsOneWidget);
      expect(find.byType(NewTaskPage, skipOffstage: false), findsNothing);
    });
  });

  testWidgets('设置的分类在左、内容在右，用量占满图标栏右边，回到对话时恢复刚才的对话和位置', (tester) async {
    fakeWeb();
    final desk = await start(tester);
    desk
      ..sessions = [session('s', title: '写周报')]
      ..items['s'] = long('甲');
    await launch(tester, desk);
    await tester.tapOn(_inList('写周报'));
    await tester.show(find.text('甲 第 39 段'));
    await tester.drag(find.byType(TimelineView), const Offset(0, 900));
    await tester.pump(const Duration(seconds: 1));
    final text = find.textContaining('甲 第').first;
    final (shown, at) = (_plain(text.evaluate().single), tester.getRect(text));

    await tester.tapOn(_entry('设置'));
    expect(tester.getRect(find.byType(SettingsPage)), const Rect.fromLTRB(52, 0, 320, 820));
    expect(tester.getRect(find.byType(AppearancePage)).left, 320);
    expect(find.byType(SessionsPage), findsNothing);
    expect(find.byTooltip('返回'), findsNothing);
    await tester.tapOn(find.text('书房的 Mac'));
    expect(tester.getRect(find.byType(ComputerSettingsPage)).left, 320);
    expect(find.byType(AppearancePage), findsNothing);
    expect(find.byTooltip('返回'), findsNothing);
    await tester.tapOn(find.text('外观'));
    expect(find.byType(AppearancePage), findsOneWidget);
    expect(find.byType(ComputerSettingsPage, skipOffstage: false), findsNothing);

    await tester.tapOn(_entry('用量'));
    expect(tester.getRect(find.byType(UsagePage)), const Rect.fromLTRB(52, 0, 1180, 820));
    expect(find.byType(SettingsPage, skipOffstage: false), findsNothing);
    expect(find.byType(SessionsPage), findsNothing);

    await tester.tapOn(_entry('对话'));
    expect(find.byType(UsagePage, skipOffstage: false), findsNothing);
    expect(find.byType(SessionsPage), findsOneWidget);
    expect(tester.getRect(find.text(shown)), at);

    // 再点一次同一个图标，也回到对话。
    await tester.tapOn(_entry('设置'));
    await tester.tapOn(_entry('设置'));
    expect(_inChat('写周报'), findsOneWidget);
    expect(find.byType(SessionsPage), findsOneWidget);
  });

  testWidgets('“需要你”在列表里展开，点一件在弹层里处理；侧栏收起时件数标在“对话”上', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [domo('agent', title: '管家'), session('a', title: '写周报'), session('b', title: '订机票')]
      ..activities = [activity('agent', waiting: 1), activity('a', waiting: 1), activity('b', waiting: 1)]
      ..items['a'] = [approval('去甲')]
      ..items['b'] = [approval('去乙')];
    await launch(tester, desk);
    final badge = find.descendant(of: find.byType(Rail), matching: find.text('3'));
    expect(badge, findsNothing);
    await tester.tapOn(find.text('2 件需要你'));
    expect(find.byType(NeedsYouRow), findsNWidgets(2));
    await tester.tapOn(need('写周报'));
    await tester.show(find.text('要继续吗 去甲'));
    expect(find.byType(BottomSheet), findsOneWidget);
    // 左边还能点另一件，只留新的弹层。
    await tester.tapOn(need('订机票'));
    await tester.show(find.text('要继续吗 去乙'));
    expect(find.byType(BottomSheet, skipOffstage: false), findsOneWidget);
    await tester.tapOn(find.text('打开对话'));
    expect(find.byType(BottomSheet), findsNothing);
    expect(_inChat('订机票'), findsOneWidget);
    expect(find.byTooltip('返回'), findsNothing);

    await tester.tapOn(_entry('对话'));
    // Domo 自己的一起算。
    expect(badge, findsOneWidget);
  });

  group('已读', () {
    Future<(FakeDesk, Computer)> open(WidgetTester tester) async {
      final desk = await start(tester);
      desk
        ..sessions = [session('s', title: '写周报')]
        ..items['s'] = long('甲');
      final computer = (await launch(tester, desk)).all.single;
      await tester.tapOn(_inList('写周报'));
      await tester.show(find.text('甲 第 39 段'));
      await tester.waitFor(() => desk.credited.contains('s'));
      return (desk, computer);
    }

    /// 完成一轮，内容也到了，返回算不算看过。
    Future<bool> finish(WidgetTester tester, FakeDesk desk, Computer computer, int at) async {
      desk.push(activity('s', status: ExecutionStatus.completed, updatedAt: at));
      await tester.waitFor(() => computer.activityOf('s')?.updatedAt == at);
      desk.emit(ended(at, 't$at', at: at));
      await tester.waitFor(() => computer.conversation('s').timeline!.lastEnd?.turnId == 't$at');
      await tester.pump(const Duration(seconds: 1));
      return !computer.unseen('s');
    }

    testWidgets('右栏停在末尾才算看过，点左栏不影响', (tester) async {
      final (desk, computer) = await open(tester);
      expect(await finish(tester, desk, computer, 2), isTrue);
      await tester.tapOn(find.text('按状态'));
      expect(await finish(tester, desk, computer, 3), isTrue);
      await tester.drag(find.byType(TimelineView), const Offset(0, 300));
      await tester.pump(const Duration(seconds: 1));
      expect(await finish(tester, desk, computer, 4), isFalse);
      await tester.tapOn(find.byTooltip('回到底部'));
      expect(computer.unseen('s'), isFalse);
    });

    testWidgets('左栏打开的菜单和右栏的弹层盖着时不算，关掉后才算', (tester) async {
      final (desk, computer) = await open(tester);
      var at = 1;
      for (final cover in [
        () => tester.longPress(_inList('写周报')),
        () async => unawaited(
          showModalBottomSheet<void>(
            context: tester.element(find.byType(TimelineView)),
            builder: (_) => const Text('盖着'),
          ),
        ),
      ]) {
        await cover();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(await finish(tester, desk, computer, ++at), isFalse);
        await back(tester);
        expect(find.byType(BottomSheet), findsNothing);
        expect(computer.unseen('s'), isFalse);
      }
    });

    testWidgets('用量、设置和新建占着右边时不算，回到对话才算', (tester) async {
      fakeWeb();
      final (desk, computer) = await open(tester);
      var at = 1;
      for (final label in ['用量', '设置', '新对话']) {
        await tester.tapOn(_entry(label));
        expect(await finish(tester, desk, computer, ++at), isFalse, reason: label);
        await (label == '新对话' ? back(tester) : tester.tapOn(_entry('对话')));
        expect(find.byType(SessionPage), findsOneWidget);
        expect(computer.unseen('s'), isFalse, reason: label);
      }
    });
  });

  group('旋转', () {
    testWidgets('来回切换后，对话、读到的位置、草稿和列表的位置都在，返回回到列表', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions = [for (var i = 0; i < 40; i++) session('a$i', title: '任务 $i', updatedAt: 1000 - i)]
        // 长短不一，换宽度后折行不同。
        ..items['a20'] = [
          for (var i = 0; i < 60; i++)
            agent('m$i', '第 $i 段。${'这里写一些会折行的内容。' * (i % 7 * 6)}', status: ItemStatus.completed),
        ];
      await launch(tester, desk);
      await tester.tapOn(find.text('再显示 35 个'));
      await tester.drag(_inList('任务 5'), const Offset(0, -700));
      await tester.pump(const Duration(seconds: 1));
      final list = tester.offsetIn(SessionsPage);
      await tester.tapOn(_inList('任务 20'));
      await tester.waitFor(() => find.textContaining('第 59 段').evaluate().isNotEmpty);
      await tester.enterText(find.byType(TextField), '还没发出');
      for (var i = 0; i < 6; i++) {
        await tester.drag(find.byType(TimelineView), const Offset(0, 600));
        await tester.pump(const Duration(seconds: 1));
      }

      /// 顶栏下沿落在第几段，小数是在这一段里的位置。
      double reading() {
        final line = tester.getRect(find.byType(TimelineView)).top + 60;
        final rows = [
          for (final element in find.textContaining(RegExp(r'^第 \d+ 段')).evaluate())
            if (tester.getRect(find.byWidget(element.widget)) case final rect when rect.bottom > line) (element, rect),
        ]..sort((a, b) => a.$2.top.compareTo(b.$2.top));
        final (first, rect) = rows.first;
        return int.parse(RegExp(r'\d+').firstMatch(_plain(first))![0]!) + max(0, line - rect.top) / rect.height;
      }

      final state = tester.state(find.byType(SessionPage));
      final before = reading();
      for (final size in [_portrait, _landscape, _portrait, _landscape]) {
        await tester.resize(size);
        await tester.pump(const Duration(seconds: 1));
        expect(tester.state(find.byType(SessionPage)), same(state));
        expect(reading(), closeTo(before, 0.3), reason: '$size');
        expect(_inChat('还没发出'), findsOneWidget);
        expect(find.byTooltip('返回'), size == _portrait ? findsOneWidget : findsNothing);
      }
      expect(tester.offsetIn(SessionsPage), list);

      // 被设置盖着时旋转，露出来后仍在原处。
      await tester.tapOn(_entry('设置'));
      await tester.resize(_portrait);
      await tester.tapOn(find.byTooltip('返回'));
      await tester.pump(const Duration(seconds: 1));
      expect(reading(), closeTo(before, 0.3));
      await tester.tapOn(find.byTooltip('返回'));
      expect(find.byType(SessionPage), findsNothing);
      expect(tester.offsetIn(SessionsPage), list);
      expect(find.text('再显示 35 个'), findsNothing);
      await tester.tapOn(_inList('任务 20'));
      expect(_inChat('还没发出'), findsOneWidget);
    });

    testWidgets('停在末尾的旋转后仍在末尾；右栏空着就停在列表', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions = [session('s', title: '写周报')]
        ..items['s'] = long('甲');
      await launch(tester, desk);
      await tester.resize(_portrait);
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.text(_hint), findsNothing);
      await tester.tapOn(find.text('写周报'));
      await tester.show(find.text('甲 第 39 段'));
      for (final size in [_landscape, _portrait]) {
        await tester.resize(size);
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('甲 第 39 段').hitTestable(), findsOneWidget);
        expect(tester.state<TimelineViewState>(find.byType(TimelineView)).atEnd, isTrue);
      }
    });

    testWidgets('在设置里旋转，正在看的一类不变', (tester) async {
      final desk = await start(tester);
      desk.sessions = [session('s', title: '写周报')];
      await launch(tester, desk);
      await tester.tapOn(_inList('写周报'));
      await tester.tapOn(_entry('设置'));
      await tester.tapOn(find.text('书房的 Mac'));
      await tester.resize(_portrait);
      expect(find.byType(ComputerSettingsPage), findsOneWidget);
      await tester.tapOn(find.byTooltip('返回'));
      expect(find.byType(SettingsPage), findsOneWidget);
      await tester.resize(_landscape);
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.byType(AppearancePage), findsOneWidget);
      await tester.tapOn(_entry('对话'));
      expect(_inChat('写周报'), findsOneWidget);
    });
  });

  testWidgets('返回先关弹层，再退右栏里的上一层，最后才退出 App', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [domo('agent', title: '管家')];
    await launch(tester, desk);
    final exits = countExits(tester);
    await tester.tapOn(_inList('管家'));
    await tester.tapOn(find.byTooltip('委派的任务'));
    await tester.longPress(_inList('管家'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(BottomSheet), findsOneWidget);
    await back(tester);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(DomoTasksPage), findsOneWidget);
    await back(tester);
    expect(find.byType(DomoTasksPage), findsNothing);
    expect(_inChat('管家'), findsOneWidget);

    // 设置里最底下的一页，返回回到对话。
    await tester.tapOn(_entry('设置'));
    await tester.tapOn(find.text('书房的 Mac'));
    await back(tester);
    expect(find.byType(SettingsPage, skipOffstage: false), findsNothing);
    expect(_inChat('管家'), findsOneWidget);
    expect(exits, isEmpty);
    await back(tester);
    expect(_inChat('管家'), findsOneWidget);
    expect(exits, hasLength(1));
  });

  testWidgets('选中底和按压底色都是圆角，两边各留 4，一行、两行和缩进的行宽度相同', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        session('a', title: '写周报', updatedAt: DateTime.now().millisecondsSinceEpoch),
        session(
          'b',
          title: '查数据',
          updatedAt: 8,
          more: {
            'delegatedFrom': {'sessionId': 'a', 'turnId': 't', 'delegationId': 'd'},
          },
        ),
      ];
    await launch(tester, desk);
    await tester.tapOn(mark('“写周报”的子对话'));
    void check(String title) {
      final row = _selected(tester);
      expect(find.descendant(of: row, matching: find.text(title)), findsOneWidget);
      final shape = find.descendant(of: row, matching: find.byType(Ink));
      final decoration = tester.widget<Ink>(shape).decoration! as BoxDecoration;
      expect(decoration.color, tester.element(shape).colors['wall.selected']);
      expect(decoration.borderRadius, TenonRadius.md);
      // Ink 自己不占位置，量它外面留好空的框。
      final (outer, inner) = (tester.getRect(row), tester.getRect(shape));
      expect((inner.left, inner.right), (Rail.width + 4, AppShell.side - 4));
      expect((inner.top, inner.bottom), (outer.top, outer.bottom - 1));
      final ink = tester.widget<RowInk>(find.descendant(of: row, matching: find.byType(RowInk)));
      expect(ink.borderRadius, TenonRadius.md);
      final box = tester.renderObject<RenderBox>(find.byWidget(ink));
      expect(ink.getRectCallback(box)!().shift(box.localToGlobal(Offset.zero)), inner);
    }

    for (final title in ['写周报', '查数据', '管家']) {
      await tester.tapOn(_inList(title));
      check(title);
    }
    await tester.tapOn(find.text('按状态'));
    await tester.tapOn(_inList('写周报'));
    check('写周报');

    // 单列仍是通栏。
    await tester.resize(_portrait);
    await tester.tapOn(find.byTooltip('返回'));
    expect(_selected(tester), findsNothing);
    final ink = tester.widget<RowInk>(find.ancestor(of: _inList('写周报'), matching: find.byType(RowInk)));
    expect((ink.side, ink.borderRadius), (false, null));
  });

  group('左栏的搜索和已归档', () {
    Finder inPage(String text) => find.descendant(of: find.byType(SessionListPage), matching: find.text(text));
    final field = find.descendant(of: find.byType(SessionListPage), matching: find.byType(TextField));
    String words(WidgetTester tester) => tester.widget<TextField>(field).controller!.text;

    Future<(FakeDesk, double)> scrolled(WidgetTester tester) async {
      final desk = await start(tester);
      desk.sessions = [
        for (var i = 0; i < 40; i++) session('a$i', title: '任务 $i', updatedAt: 1000 - i),
        session('x', title: '旧方案', more: {'archived': true}),
        session('y', title: '旧报价', more: {'archived': true}),
      ];
      await launch(tester, desk);
      await tester.tapOn(find.text('再显示 35 个'));
      await tester.drag(_inList('任务 5'), const Offset(0, -700));
      await tester.pump(const Duration(seconds: 1));
      return (desk, tester.offsetIn(SessionsPage));
    }

    testWidgets('就地搜索，右栏不动，接着点下一条；清空或关闭后列表的位置不变', (tester) async {
      final (_, before) = await scrolled(tester);
      await tester.tapOn(_inList('任务 20'));
      final chat = tester.state(find.byType(SessionPage));
      await tester.tapOn(find.byTooltip('搜索'));
      expect(tester.getRect(find.byType(SessionListPage)), const Rect.fromLTRB(52, 0, 320, 820));
      expect(find.byType(SessionsPage), findsNothing);
      expect(tester.state(find.byType(SessionPage)), same(chat));
      expect(
        tester
            .widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText)))
            .focusNode
            .hasPrimaryFocus,
        isTrue,
      );

      await tester.enterText(field, '任务 1');
      await tester.pump();
      for (final title in ['任务 11', '任务 12']) {
        await tester.tapOn(inPage(title));
        expect(_inChat(title), findsOneWidget);
        expect(find.byType(SessionPage, skipOffstage: false), findsOneWidget);
        expect(words(tester), '任务 1');
        expect(inPage('任务 13'), findsOneWidget);
        expect(
          find.descendant(
            of: _selected(tester, in_: SessionListPage),
            matching: find.text(title),
          ),
          findsOneWidget,
        );
      }
      await tester.tapOn(find.byTooltip('清空'));
      expect(find.byType(SessionListPage), findsNothing);
      expect(tester.offsetIn(SessionsPage), before);
      expect(_inChat('任务 12'), findsOneWidget);

      await tester.tapOn(find.byTooltip('搜索'));
      expect(words(tester), isEmpty);
      await tester.tapOn(find.byTooltip('返回'));
      expect(find.byType(SessionListPage), findsNothing);
      expect(tester.offsetIn(SessionsPage), before);
      expect(_inChat('任务 12'), findsOneWidget);
    });

    testWidgets('删掉没选定的拼音不关闭搜索', (tester) async {
      await scrolled(tester);
      await tester.tapOn(find.byTooltip('搜索'));
      await tester.showKeyboard(field);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'zh',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        ),
      );
      await tester.pump();
      tester.testTextInput.updateEditingValue(TextEditingValue.empty);
      await tester.pump();
      expect(find.byType(SessionListPage), findsOneWidget);
      await tester.enterText(field, '周报');
      await tester.enterText(field, '');
      await tester.pump();
      expect(find.byType(SessionListPage), findsNothing);
    });

    testWidgets('已归档在左栏打开，点一条在右栏看，返回回到列表原位；系统的返回也先关它', (tester) async {
      final (_, before) = await scrolled(tester);
      final exits = countExits(tester);
      await tester.drag(find.byType(SessionsPage), const Offset(0, -3000));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      final end = tester.offsetIn(SessionsPage);
      expect(end, greaterThan(before));
      await tester.tapOn(find.text('已归档'));
      expect(tester.getRect(find.byType(SessionListPage)).right, 320);
      await tester.tapOn(inPage('旧方案'));
      expect(_inChat('旧方案'), findsOneWidget);
      await tester.tapOn(inPage('旧报价'));
      expect(_inChat('旧报价'), findsOneWidget);
      await tester.tapOn(find.byTooltip('返回'));
      expect(find.byType(SessionListPage), findsNothing);
      expect(tester.offsetIn(SessionsPage), end);
      expect(_inChat('旧报价'), findsOneWidget);

      await tester.tapOn(find.text('已归档'));
      await back(tester);
      expect(find.byType(SessionListPage), findsNothing);
      expect(exits, isEmpty);
      await back(tester);
      expect(exits, hasLength(1));
    });

    testWidgets('旋转时搜索的词、结果的位置和右栏的对话都在，单列时从对话返回到搜索，再返回到列表', (tester) async {
      final (_, before) = await scrolled(tester);
      await tester.tapOn(find.byTooltip('搜索'));
      await tester.enterText(field, '任务');
      await tester.pump();
      await tester.tapOn(inPage('再显示 20 个'));
      await tester.drag(inPage('任务 5'), const Offset(0, -300));
      await tester.pump(const Duration(seconds: 1));
      double results() => tester
          .state<ScrollableState>(
            find.descendant(
              of: find.descendant(of: find.byType(SessionListPage), matching: find.byType(ListView)),
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .pixels;
      final at = results();
      expect(at, greaterThan(100));

      // 右栏空着，单列时整页是搜索。
      await tester.resize(_portrait);
      expect(tester.getSize(find.byType(SessionListPage)), _portrait);
      expect((words(tester), results()), ('任务', at));
      await tester.tapOn(inPage('任务 8'));
      expect(_inChat('任务 8'), findsOneWidget);
      await tester.resize(_landscape);
      expect(tester.getRect(find.byType(SessionListPage)).right, 320);
      expect((words(tester), results()), ('任务', at));
      expect(_inChat('任务 8'), findsOneWidget);
      expect(find.descendant(of: find.byType(SessionPage), matching: find.byTooltip('返回')), findsNothing);

      await tester.resize(_portrait);
      expect(_inChat('任务 8'), findsOneWidget);
      await back(tester);
      expect((words(tester), results()), ('任务', at));
      await back(tester);
      expect(find.byType(SessionListPage), findsNothing);
      expect(tester.offsetIn(SessionsPage), before);

      // 单列时打开的搜索，转成横屏后移到左栏。
      await tester.tapOn(find.byTooltip('搜索'));
      await tester.enterText(field, '任务 3');
      await tester.pump();
      await tester.tapOn(inPage('任务 30'));
      await tester.resize(_landscape);
      expect(tester.getRect(find.byType(SessionListPage)).right, 320);
      expect(words(tester), '任务 3');
      expect(_inChat('任务 30'), findsOneWidget);
      await tester.tapOn(find.byTooltip('返回'));
      expect(find.byType(SessionListPage, skipOffstage: false), findsNothing);
      expect(_inChat('任务 30'), findsOneWidget);
    });

    testWidgets('盖住列表时，需要你的件数标在“对话”上', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions = [session('a', title: '写周报')]
        ..activities = [activity('a', waiting: 1)];
      await launch(tester, desk);
      final badge = find.descendant(of: find.byType(Rail), matching: find.text('1'));
      expect(badge, findsNothing);
      await tester.tapOn(find.byTooltip('搜索'));
      expect(badge, findsOneWidget);
    });
  });

  group('待查看和提醒', () {
    /// 对话在列表里排在哪个分区标题下面。
    String place(WidgetTester tester, String title) {
      final y = tester.getTopLeft(_inList(title)).dy;
      return [
        for (final name in ['待查看', '运行中 1', '今天'])
          if (_inList(name).evaluate().isNotEmpty && tester.getTopLeft(_inList(name)).dy < y) name,
      ].last;
    }

    testWidgets('点开“待查看”的一条，看过后仍在原分区，切到别的对话或离开才挪走', (tester) async {
      fakeWeb();
      final desk = await start(tester);
      final now = DateTime.now().millisecondsSinceEpoch;
      desk.sessions = [
        for (final (index, id) in ['a', 'b', 'c'].indexed) session(id, title: '任务 $id', updatedAt: now - index),
      ];
      final computer = (await launch(tester, desk)).all.single;
      await tester.tapOn(find.text('按状态'));
      for (final id in ['a', 'b']) {
        desk
          ..items[id] = [agent('m', '做完了', status: ItemStatus.completed)]
          ..entities[id] = [session(id, title: '任务 $id', updatedAt: now), turn('t$id', ExecutionStatus.completed)]
          ..push(activity(id, status: ExecutionStatus.completed, updatedAt: now));
      }
      await tester.waitFor(() => _inList('待查看').evaluate().isNotEmpty && computer.unseen('b'));
      await tester.pump();
      expect(
        [
          for (final id in ['a', 'b', 'c']) place(tester, '任务 $id'),
        ],
        ['待查看', '待查看', '今天'],
      );

      await tester.tapOn(_inList('任务 a'));
      await tester.waitFor(() => !computer.unseen('a'));
      await tester.pump();
      expect(place(tester, '任务 a'), '待查看');
      await tester.tapOn(_inList('任务 b'));
      await tester.waitFor(() => !computer.unseen('b'));
      await tester.pump();
      expect(
        [
          for (final id in ['a', 'b']) place(tester, '任务 $id'),
        ],
        ['今天', '待查看'],
      );

      // 去别处也算离开，回来已经挪走。
      await tester.tapOn(_entry('用量'));
      await tester.tapOn(_entry('对话'));
      expect(_inChat('任务 b'), findsOneWidget);
      expect(_inList('待查看'), findsNothing);
    });

    for (final (name, target) in [('换到别的对话', _inList('订机票')), ('去用量', _entry('用量'))]) {
      testWidgets('看过到期提醒的对话，$name后清掉提醒', (tester) async {
        fakeWeb();
        final desk = await start(tester);
        desk
          ..sessions = [
            session('a', title: '写周报', more: {'snoozedUntil': 1}),
            session('b', title: '订机票', updatedAt: DateTime.now().millisecondsSinceEpoch),
          ]
          ..items['a'] = [agent('m', '写好了', status: ItemStatus.completed)];
        await launch(tester, desk);
        await tester.tapOn(find.text('按状态'));
        expect(place(tester, '写周报'), '待查看');
        await tester.tapOn(_inList('写周报'));
        await tester.show(find.text('写好了'));
        expect(desk.commands.whereType<UpdateSession>(), isEmpty);
        expect(place(tester, '写周报'), '待查看');
        await tester.tapOn(target);
        await tester.waitFor(() => desk.commands.whereType<UpdateSession>().isNotEmpty);
        final json = desk.commands.whereType<UpdateSession>().single.toJson()..remove('type');
        expect(json, {'sessionId': 'a', 'snoozedUntil': null});
      });
    }
  });

  testWidgets('分栏撤销稍后提醒，不切换右栏的对话', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('a', title: '写周报'), session('b', title: '订机票')];
    await launch(tester, desk);
    await tester.tapOn(_inList('订机票'));
    final chat = tester.state(find.byType(SessionPage));
    await tester.longPress(_inList('写周报'));
    await tester.pump();
    await tester.tapOn(find.descendant(of: find.byType(BottomSheet), matching: find.text('稍后提醒')));
    await tester.tapOn(find.text('明天早上'));
    await tester.tapOn(find.text('撤销'));
    final changes = desk.commands.whereType<UpdateSession>();
    await tester.waitFor(() => changes.length == 2);
    expect(changes.first.snoozedUntil!.value, isNotNull);
    expect(changes.last.snoozedUntil!.value, isNull);
    expect(tester.state(find.byType(SessionPage)), same(chat));
  });

  group('归档', () {
    Future<(FakeDesk, Computer)> prepare(WidgetTester tester) async {
      final desk = await start(tester);
      desk
        ..sessions = [
          for (final (id, title) in [('a', '写周报'), ('b', '订机票')]) session(id, title: title),
          session('child', title: '核对', parent: 'a'),
        ]
        ..items['a'] = [
          const SubagentItem(
            id: 'one',
            turnId: 't',
            status: ItemStatus.running,
            task: '核对侧边栏',
            childSessionId: 'child',
          ),
        ]
        ..items['child'] = [agent('r', '没有溢出', status: ItemStatus.completed)]
        ..answer = (request) {
          if (request.command case UpdateSession(:final sessionId, :final archived?)) {
            desk.archive(sessionId, archived);
            return Response(
              requestId: request.requestId,
              result: desk.sessions.firstWhere((session) => session.id == sessionId),
            );
          }
          return null;
        };
      return (desk, (await launch(tester, desk)).all.single);
    }

    Future<void> archive(WidgetTester tester, String title) async {
      await tester.longPress(_inList(title));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tapOn(find.descendant(of: find.byType(BottomSheet), matching: find.text('归档')));
      await tester.waitFor(() => _inList(title).evaluate().isEmpty);
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('归档正看着的，右栏回到空白，撤销后回到列表并重新打开；提示会自己消失', (tester) async {
      final (desk, computer) = await prepare(tester);
      desk.push(activity('a', status: ExecutionStatus.completed, updatedAt: 5));
      await tester.waitFor(() => computer.unseen('a'));
      computer.markSeen(computer.activityOf('a'));
      await tester.tapOn(_inList('写周报'));
      // 看着它的子 Agent 时也算。
      await tester.tapOn(find.textContaining('核对侧边栏'));
      await tester.show(find.text('没有溢出'));
      await archive(tester, '写周报');
      expect(find.text(_hint), findsOneWidget);
      expect(find.byType(SessionPage, skipOffstage: false), findsNothing);

      await tester.tapOn(find.text('撤销'));
      await tester.show(_inList('写周报'));
      await tester.show(_inChat('写周报'));
      expect(find.byTooltip('返回'), findsNothing);
      expect(computer.unseen('a'), isFalse);

      await archive(tester, '写周报');
      expect(find.text('撤销'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('撤销'), findsNothing);
    });

    testWidgets('归档别的对话，右栏不动，撤销后也不动', (tester) async {
      await prepare(tester);
      await tester.tapOn(_inList('订机票'));
      final chat = tester.state(find.byType(SessionPage));
      await archive(tester, '写周报');
      expect(tester.state(find.byType(SessionPage)), same(chat));
      await tester.tapOn(find.text('撤销'));
      await tester.show(_inList('写周报'));
      expect(tester.state(find.byType(SessionPage)), same(chat));
    });

    testWidgets('撤销归档后，没发出去的话还在', (tester) async {
      await prepare(tester);
      await tester.tapOn(_inList('写周报'));
      await tester.enterText(_input, '还没写完');
      await tester.tapOn(_inList('订机票'));
      await archive(tester, '写周报');
      await tester.tapOn(find.text('撤销'));
      await tester.show(_inList('写周报'));
      await tester.tapOn(_inList('写周报'));
      expect(_inChat('还没写完'), findsOneWidget);
    });

    testWidgets('归档时派到其他项目的对话一起归档，正看着它的右栏也回到空白', (tester) async {
      final (desk, computer) = await prepare(tester);
      final below = session(
        'far',
        title: '查资料',
        more: {
          'projectId': 'other',
          'delegatedFrom': {'sessionId': 'a', 'delegationId': 'd'},
        },
      );
      desk.changeSessions([...desk.sessions, below]);
      await tester.waitFor(() => computer.sessions!.any((session) => session.id == 'far'));
      await tester.pump();
      await tester.tapOn(_inList('查资料'));
      await archive(tester, '写周报');
      expect(find.text(_hint), findsOneWidget);
    });

    testWidgets('新建盖着时归档下面的对话，返回是空白', (tester) async {
      await prepare(tester);
      await tester.tapOn(_inList('写周报'));
      await tester.tapOn(_entry('新对话'));
      await archive(tester, '写周报');
      expect(find.byType(NewTaskPage), findsOneWidget);
      await back(tester);
      expect(find.text(_hint), findsOneWidget);
    });

    testWidgets('在别处归档，列表里没有了，右栏仍留着', (tester) async {
      final (desk, _) = await prepare(tester);
      await tester.tapOn(_inList('写周报'));
      final chat = tester.state(find.byType(SessionPage));
      desk.archive('a', true);
      await tester.waitFor(() => _inList('写周报').evaluate().isEmpty);
      expect(tester.state(find.byType(SessionPage)), same(chat));
      expect(_inChat('写周报'), findsOneWidget);
    });

    testWidgets('单列时撤销归档，恢复列表，不打开对话', (tester) async {
      await prepare(tester);
      await tester.resize(_portrait);
      await archive(tester, '写周报');
      await tester.tapOn(find.text('撤销'));
      await tester.show(_inList('写周报'));
      expect(find.byType(SessionPage), findsNothing);
    });
  });

  testWidgets('用量页最外层的返回只在单列时有，旋转后跟着变', (tester) async {
    final web = fakeWeb();
    final desk = await start(tester);
    await launch(tester, desk);
    await tester.tapOn(_entry('用量'));
    await tester.waitFor(() => find.byType(CircularProgressIndicator).evaluate().isEmpty);
    web.send({'type': 'loaded', 'inflate': false});
    expect(web.posts.singleWhere((post) => post['type'] == 'init')['closable'], isFalse);
    await tester.resize(_portrait);
    expect(web.posts.lastWhere((post) => post['type'] == 'closable')['closable'], isTrue);
    await tester.resize(_landscape);
    expect(web.posts.lastWhere((post) => post['type'] == 'closable')['closable'], isFalse);
  });

  testWidgets('看大图占整个窗口，这时来的回复不算看过', (tester) async {
    final desk = await start(tester);
    final image = (await rootBundle.load('assets/domo/wood/ram/body.webp')).buffer.asUint8List();
    desk
      ..sessions = [session('s', title: '写周报')]
      ..items['s'] = [agent('a', '![界面预览](preview.png)')]
      ..answer = (request) => request.command is ReadSessionImage
          ? Response(
              requestId: request.requestId,
              result: SessionImageData(
                version: 'one',
                mimeType: SessionImageDataMimeType.imageWebp,
                size: image.length,
                offset: 0,
                data: base64Encode(image),
              ),
            )
          : null;
    final computer = (await launch(tester, desk)).all.single;
    await tester.tapOn(_inList('写周报'));
    await tester.waitFor(
      () => find.descendant(of: mark('查看图片 界面预览'), matching: find.byType(Image)).evaluate().isNotEmpty,
    );
    await tester.tapOn(mark('查看图片 界面预览'));
    await tester.show(find.byType(InteractiveViewer));
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.getSize(find.ancestor(of: find.byType(InteractiveViewer), matching: find.byType(Scaffold))),
      _landscape,
    );
    desk.push(activity('s', status: ExecutionStatus.completed, updatedAt: 9));
    await tester.waitFor(() => computer.activityOf('s')?.updatedAt == 9);
    desk.emit(ended(2, 't', at: 9));
    await tester.waitFor(() => computer.conversation('s').timeline!.lastEnd?.turnId == 't');
    await tester.pump(const Duration(seconds: 1));
    expect(computer.unseen('s'), isTrue);
    await back(tester);
    expect(_inChat('写周报'), findsOneWidget);
    expect(computer.unseen('s'), isFalse);
  });

  testWidgets('编辑搭档占整个窗口', (tester) async {
    final desk = await start(tester);
    desk.runtimes = [runtime('claude')];
    final computers = await launch(tester, desk);
    await tester.waitFor(() => computers.all.single.partners != null);
    await tester.tapOn(_entry('设置'));
    await tester.tapOn(find.text('书房的 Mac'));
    await tester.tapOn(find.text('新建搭档'));
    expect(tester.getSize(find.byType(PartnerPage)), _landscape);
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.byType(ComputerSettingsPage), findsOneWidget);
  });

  group('背景', () {
    /// 铺满整个窗口的背景。外观里的预览是另一小块。
    WallPainter wall(WidgetTester tester) {
      final window = Offset.zero & (tester.view.physicalSize / tester.view.devicePixelRatio);
      return [
            for (final element in find.byType(WallPaper).evaluate())
              if (tester.getRect(find.byWidget(element.widget)) == window) element,
          ]
          .map((paper) => find.descendant(of: find.byWidget(paper.widget), matching: find.byType(CustomPaint)))
          .map((paint) => tester.widget<CustomPaint>(paint).painter! as WallPainter)
          .single;
    }

    /// 右栏各页自己的底色。
    Iterable<Color?> grounds(WidgetTester tester) => find
        .byType(Scaffold)
        .evaluate()
        .map((page) => (page.widget as Scaffold).backgroundColor ?? Theme.of(page).scaffoldBackgroundColor);

    testWidgets('整个窗口只画一张，压印只在右栏；收起侧栏、旋转、去新建、设置和用量都不变', (tester) async {
      fakeWeb();
      final desk = await start(tester);
      desk
        ..sessions = [session('s', title: '写周报')]
        ..items['s'] = [agent('a', '写好了', status: ItemStatus.completed)];
      await launch(tester, desk);
      await tester.waitFor(() => wall(tester).joint != null);

      void check(double side, {int papers = 1}) {
        expect(find.byType(WallPaper), findsNWidgets(papers));
        expect(wall(tester).side, side);
        expect(wall(tester).joint, isNotNull);
        expect(grounds(tester), everyElement(Colors.transparent));
      }

      check(320);
      await tester.tapOn(_inList('写周报'));
      check(320);
      await tester.tapOn(_entry('对话'));
      check(Rail.width);
      await tester.tapOn(_entry('新对话'));
      check(Rail.width);
      await tester.tapOn(find.byTooltip('返回'));
      await tester.tapOn(_entry('用量'));
      check(Rail.width);
      await tester.tapOn(_entry('设置'));
      // 外观的预览里有一小块。
      check(320, papers: 2);
      await tester.tapOn(find.text('书房的 Mac'));
      check(320);

      await tester.tapOn(_entry('对话'));
      await tester.resize(_portrait);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(WallPaper), findsOneWidget);
      // 单列时在对话里，整页都有压印，换过去的第一帧就有。
      expect(wall(tester).side, 0);
      expect(wall(tester).joint, isNotNull);
      await tester.resize(_landscape);
      check(Rail.width);
    });

    testWidgets('右栏里滑进一页时带着自己那一块，停下后只剩一张', (tester) async {
      final desk = await start(tester);
      desk
        ..coordinator = 'lead'
        ..sessions = [domo('agent', title: '管家')];
      await launch(tester, desk);
      await tester.tapOn(_inList('管家'));
      await tester.tap(find.byTooltip('委派的任务'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(WallPaper), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(DomoTasksPage), findsOneWidget);
      expect(find.byType(WallPaper), findsOneWidget);
    });

    testWidgets('图片也是一整张，左栏和没有对话的整页垫一层半透明底，对话下面没有', (tester) async {
      final desk = await start(tester);
      desk.sessions = [session('s', title: '写周报')];
      final folder = Directory.systemTemp.createTempSync('tenon-split');
      addTearDown(() => folder.deleteSync(recursive: true));
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => folder.path,
      );
      final computers = await launch(tester, desk);
      await tester.runAsync(() => computers.appearance.useImage(pixel));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final glass = tester.element(find.byType(Rail)).colors.glass;
      expect(tester.getRect(find.byType(WallPaper)), Offset.zero & _landscape);
      final under = find.ancestor(
        of: find.byType(Rail),
        matching: find.byWidgetPredicate((widget) => widget is ColoredBox && widget.color == glass),
      );
      expect(tester.getRect(under), const Rect.fromLTRB(0, 0, 320, 820));
      await tester.tapOn(_inList('写周报'));
      expect(grounds(tester), [Colors.transparent]);
      await tester.tapOn(_entry('新对话'));
      expect(grounds(tester), [glass]);
    });
  });

  testWidgets('两倍字号下左栏不溢出', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '名字很长很长很长很长的管家'),
        session('a', title: '标题很长很长很长很长的对话', pinned: true),
        session('b', title: '另一个标题很长很长很长的对话'),
        session('x', title: '归档的标题也很长很长很长', more: {'archived': true}),
      ]
      ..activities = [
        activity('agent', waiting: 1, text: '要不要发布这个版本'),
        activity('a', waiting: 1, text: '要运行一条很长很长的命令吗'),
        activity('b', status: ExecutionStatus.failed, updatedAt: 9),
      ];
    await launch(tester, desk, size: const Size(760, 480));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pump();
    // 溢出会作为异常让测试失败。
    await tester.ensureVisible(find.textContaining('件需要你').first);
    await tester.tapOn(find.textContaining('件需要你').first);
    await tester.tapOn(find.text('按状态'));
    await tester.drag(find.byType(SessionsPage), const Offset(0, -300));
    await tester.pump(const Duration(seconds: 1));
    // 搜索和已归档。
    await tester.tapOn(find.byTooltip('搜索'));
    await tester.enterText(find.byType(TextField), '标题很长');
    await tester.pump();
    expect(find.descendant(of: find.byType(SessionListPage), matching: find.byType(TallRow)), findsNWidgets(2));
    await tester.tapOn(find.byTooltip('返回'));
    await tester.drag(find.byType(SessionsPage), const Offset(0, -3000));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapOn(find.text('已归档'));
    await tester.show(find.text('恢复'));
    await tester.tapOn(_entry('对话'));
    await tester.tapOn(_entry('设置'));
    expect(tester.takeException(), isNull);
  });
}
