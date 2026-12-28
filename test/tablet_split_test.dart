import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/new_task.dart';
import 'package:tenon_mobile/ui/appearance_page.dart';
import 'package:tenon_mobile/ui/computer_settings_page.dart';
import 'package:tenon_mobile/ui/domo_tasks_page.dart';
import 'package:tenon_mobile/ui/home_page.dart';
import 'package:tenon_mobile/ui/needs_you_row.dart';
import 'package:tenon_mobile/ui/new_task_page.dart';
import 'package:tenon_mobile/ui/partner_page.dart';
import 'package:tenon_mobile/ui/rail.dart';
import 'package:tenon_mobile/ui/session_list_page.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/sessions_page.dart';
import 'package:tenon_mobile/ui/settings_page.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_mobile/ui/usage_page.dart';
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

/// 列表里标成正在看的行。
Finder _selected(WidgetTester tester) {
  final color = tester.element(find.byType(SessionsPage)).colors['wall.selected'];
  return find.descendant(
    of: find.byType(SessionsPage),
    matching: find.byWidgetPredicate((widget) => widget is ColoredBox && widget.color == color),
  );
}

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
    for (final label in ['新对话', '对话', '用量统计', '设置']) {
      final rect = tester.getRect(_entry(label));
      expect(rect.width, greaterThanOrEqualTo(44));
      expect(rect.height, greaterThanOrEqualTo(44));
      expect(rect.top, greaterThanOrEqualTo(top));
      top = rect.bottom;
    }
    expect(top, greaterThan(760));
    expect(find.byTooltip('搜索'), findsOneWidget);
    for (final label in ['新对话', '用量统计', '设置']) {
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
    await tester.tapOn(find.byTooltip('派出的任务'));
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
      await tester.waitFor(
        () => tester.widget<FilledButton>(find.widgetWithText(FilledButton, '开始')).onPressed != null,
      );
      return (computers.all.single.newTask, created);
    }

    testWidgets('在右栏打开，可以返回刚才的对话；建好后右栏只剩新的对话', (tester) async {
      final (_, created) = await prepare(tester);
      await tester.tapOn(find.byTooltip('返回'));
      expect(_inChat('写周报'), findsOneWidget);
      await tester.tapOn(_entry('新对话'));
      expect(find.text('做一件事'), findsOneWidget);
      await tester.tapOn(find.text('开始'));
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
      await tester.tapOn(find.text('开始'));
      await tester.tapOn(_entry('用量统计'));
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

    await tester.tapOn(_entry('用量统计'));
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
      for (final label in ['用量统计', '设置', '新对话']) {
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
    await tester.tapOn(find.byTooltip('派出的任务'));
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

  testWidgets('右栏还没有对话时，搜索能返回空白页，打开的结果能返回搜索', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('s', title: '写周报')];
    await launch(tester, desk);
    await tester.tapOn(find.byTooltip('搜索'));
    expect(tester.getRect(find.byType(SessionListPage)).left, 320);
    await tester.tapOn(find.descendant(of: find.byType(SessionListPage), matching: find.text('写周报')));
    expect(_inChat('写周报'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.byType(SessionListPage), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.text(_hint), findsOneWidget);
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

  testWidgets('两倍字号下左栏不溢出', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '名字很长很长很长很长的管家'),
        session('a', title: '标题很长很长很长很长的对话', pinned: true),
        session('b', title: '另一个标题很长很长很长的对话'),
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
    await tester.tapOn(find.textContaining('件需要你').first);
    await tester.tapOn(find.text('按状态'));
    await tester.drag(find.byType(SessionsPage), const Offset(0, -300));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapOn(_entry('对话'));
    await tester.tapOn(_entry('设置'));
    expect(tester.takeException(), isNull);
  });
}
