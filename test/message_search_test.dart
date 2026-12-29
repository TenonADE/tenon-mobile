import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/message_search.dart';
import 'package:tenon_mobile/ui/found_mark.dart';
import 'package:tenon_mobile/ui/message_hits.dart';
import 'package:tenon_mobile/ui/new_task_page.dart';
import 'package:tenon_mobile/ui/session_list_page.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/tall_row.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

MessageMatches _found(List<MessageMatch> matches, {bool more = false, List<String>? inside}) =>
    MessageMatches(matches: matches, hasMore: more, moreSessionIds: inside);

const _none = MessageMatches(matches: [], hasMore: false);

void main() {
  Future<FakeDesk> start(WidgetTester tester, {String name = '书房的 Mac'}) async => (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start(name: name);
  }))!;

  /// 启动 App 并打开搜索页。
  Future<Computers> launch(WidgetTester tester, List<FakeDesk> desks, {Size? size}) async {
    tester.usePhone();
    if (size != null) tester.view.physicalSize = size * 3;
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
    await tester.tapOn(find.byTooltip('搜索'));
    return computers;
  }

  final field = find.descendant(of: find.byType(SessionListPage), matching: find.byType(TextField));

  /// 停下输入，直到开始搜。
  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
  }

  List<String> asked(FakeDesk desk) => [for (final command in desk.commands.whereType<SearchMessages>()) command.query];

  /// 结果里的文字，按从上到下。
  List<String> rows(WidgetTester tester) {
    final all = find.byType(TallRow).evaluate().toList()
      ..sort(
        (a, b) =>
            tester.getTopLeft(find.byWidget(a.widget)).dy.compareTo(tester.getTopLeft(find.byWidget(b.widget)).dy),
      );
    return [for (final row in all) (row.widget as TallRow).name];
  }

  test('几个词分开写，每个都要出现', () {
    expect(matchesAll('周报 tenon', '写周报 Tenon'), isTrue);
    expect(matchesAll('  TENON　周报 ', '写周报 tenon'), isTrue);
    expect(matchesAll('周报 合同', '写周报 tenon'), isFalse);
    expect(matchesAll(' ', '写周报'), isTrue);
  });

  test('命中的词前面只留 10 个字，不切开一个字符', () {
    expect(match('s', 'i', '先看部署', '部署').parts, ('先看', '部署', ''));
    expect(match('s', 'i', '${'😀' * 30}部署完成', '部署').parts, ('…${'😀' * 10}', '部署', '完成'));
  });

  testWidgets('词分开写也搜得到标题，已归档的写明；下面接着列消息内容', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [
        session('a', title: '写周报', updatedAt: 3),
        session('b', title: '修登录', updatedAt: 2),
        session('x', title: '旧周报', more: {'archived': true}),
      ]
      ..search = (_) async => _found([
        match('b', 'i', '这周的周报里写上登录的修复', '周报', role: MessageMatchRole.user),
        match('x', 'j', '周报已经整理好', '周报', archived: true, title: '旧周报'),
      ]);
    await launch(tester, [desk]);
    // 没有输入时和首页一样，不列已归档的。
    expect(rows(tester), ['写周报', '修登录']);
    await tester.waitFor(
      () => desk.commands.whereType<ListSessions>().any((command) => command.includeArchived ?? false),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await type(tester, '报 TENON');
    await tester.show(find.text('已归档'));
    expect(rows(tester).take(2), ['写周报', '旧周报']);
    await tester.show(find.text('消息内容'));
    expect(asked(desk), ['报 TENON']);
    expect(rows(tester), ['写周报', '旧周报', '修登录', '旧周报']);
    expect(find.textContaining('你：这周的周报里写上登录的修复'), findsOneWidget);
    expect(find.textContaining('Agent：周报已经整理好'), findsOneWidget);
    expect(find.text('已归档'), findsNWidgets(2));
    // 已归档的也能打开。
    await tester.tapOn(find.textContaining('周报已经整理好'));
    expect(find.descendant(of: find.byType(SessionPage), matching: find.text('旧周报')), findsOneWidget);
  });

  testWidgets('打字很快时只搜最后的词，旧词晚到的结果作废，电脑也停下', (tester) async {
    final desk = await start(tester);
    final slow = Completer<MessageMatches>();
    desk
      ..sessions = [session('a', title: '对话')]
      ..search = (command) =>
          command.query == '旧词' ? slow.future : Future.value(_found([match('a', 'i', '新词在这', '新词')]));
    await launch(tester, [desk]);
    await tester.enterText(field, '旧');
    await tester.pump(const Duration(milliseconds: 100));
    await type(tester, '旧词');
    await tester.waitFor(() => asked(desk).isNotEmpty);
    await type(tester, '新词');
    await tester.waitFor(() => desk.cancelled.isNotEmpty);
    slow.complete(_found([match('a', 'j', '旧词在这', '旧词')]));
    await tester.show(find.textContaining('新词在这'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('旧词在这'), findsNothing);
    expect(asked(desk), ['旧词', '新词']);
  });

  testWidgets('先回来的先显示，后回来的补在下面，前面的不动', (tester) async {
    final (fast, slow) = (await start(tester), await start(tester, name: '客厅的 Mac'));
    final reply = Completer<MessageMatches>();
    fast
      ..sessions = [session('a', title: '甲')]
      ..search = (_) async => _found([match('a', 'i', '甲说部署', '部署')]);
    slow
      ..sessions = [session('b', title: '乙')]
      ..search = (_) => reply.future;
    await launch(tester, [fast, slow]);
    await type(tester, '部署');
    await tester.show(find.textContaining('甲说部署'));
    final before = tester.getTopLeft(find.textContaining('甲说部署'));
    expect(find.text('正在搜索消息内容…'), findsOneWidget);
    // 后回来的更新，也排在后面。
    reply.complete(_found([match('b', 'j', '乙说部署', '部署', at: DateTime.now().millisecondsSinceEpoch)]));
    await tester.show(find.textContaining('乙说部署'));
    expect(tester.getTopLeft(find.textContaining('甲说部署')), before);
    expect(rows(tester), ['甲', '乙']);
    expect(find.text('正在搜索消息内容…'), findsNothing);
  });

  testWidgets('没连上、版本太旧和出错的分别写明；连上后补搜，补在下面', (tester) async {
    final (good, off, old, bad) = (
      await start(tester),
      await start(tester, name: '客厅的 Mac'),
      await start(tester, name: '旧电脑'),
      await start(tester, name: '坏电脑'),
    );
    good
      ..sessions = [session('a', title: '甲')]
      ..search = (_) async => _found([match('a', 'i', '甲说部署', '部署')]);
    off
      ..sessions = [
        session('b', title: '乙'),
        session('x', title: '部署旧站', more: {'archived': true}),
      ]
      ..search = (_) async => _found([match('b', 'j', '乙说部署', '部署')]);
    bad.search = (_) async => throw StateError('');
    final computers = await launch(tester, [good, off, old, bad]);
    final restore = off.cut();
    await tester.waitFor(() => find.byType(TallRow).evaluate().isNotEmpty && !computers.all[1].usable);
    await type(tester, '部署');
    await tester.show(find.textContaining('甲说部署'));
    await tester.show(find.textContaining('没有搜到 坏电脑 上的消息内容：搜索出错'));
    expect(find.textContaining('没有搜到 客厅的 Mac：没连上'), findsOneWidget);
    expect(find.textContaining('没有搜到 旧电脑 上的消息内容：那里的 Tenon 版本太旧'), findsOneWidget);
    expect(asked(off), isEmpty);
    final before = tester.getTopLeft(find.textContaining('甲说部署'));

    restore();
    await tester.show(find.textContaining('乙说部署'));
    expect(find.textContaining('没连上'), findsNothing);
    expect(tester.getTopLeft(find.textContaining('甲说部署')), before);
    // 全部没连上时，不说成没有结果。
    good.cut();
    off.cut();
    bad.cut();
    old.cut();
    await tester.waitFor(() => computers.all.every((computer) => !computer.usable));
    await type(tester, '别的');
    expect(find.textContaining('没有搜消息内容'), findsOneWidget);
    expect(find.textContaining('没有搜到 书房的 Mac、客厅的 Mac、旧电脑、坏电脑：没连上'), findsOneWidget);
  });

  testWidgets('超过 256 个字时写明，不发请求；都没有时说明搜了什么', (tester) async {
    final desk = await start(tester);
    desk.search = (_) async => _none;
    await launch(tester, [desk]);
    await type(tester, '😀' * 257);
    expect(find.text('没有搜消息内容：搜索词最多 256 个字'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(asked(desk), isEmpty);
    await type(tester, '😀' * 256);
    await tester.show(find.textContaining('以及你和 Agent 说过的话'));
    expect(asked(desk), hasLength(1));
  });

  testWidgets('首页只看一台时只搜它，写明搜的是哪台', (tester) async {
    final (one, two) = (await start(tester), await start(tester, name: '客厅的 Mac'));
    one
      ..sessions = [session('a', title: '部署甲')]
      ..search = (_) async => _none;
    two
      ..sessions = [session('b', title: '部署乙')]
      ..search = (_) async => _none;
    final computers = await launch(tester, [one, two]);
    expect(find.textContaining('只搜'), findsNothing);
    computers.view.computer = computers.all.last.host.id;
    await tester.pump();
    expect(find.text('只搜 客厅的 Mac，和首页选的电脑一样'), findsOneWidget);
    await type(tester, '部署');
    await tester.waitFor(() => asked(two).isNotEmpty);
    expect(asked(one), isEmpty);
    expect(rows(tester), ['部署乙']);
  });

  testWidgets('搜索空项目按名称优先、路径其次，只列选中电脑的前六个，点开选好项目', (tester) async {
    final hidden = await start(tester);
    final shown = await start(tester, name: '客厅的 Mac');
    hidden.projects = const [Project(id: 'h', deviceId: 'host', name: '部署隐藏', path: '/hidden')];
    shown
      ..projects = [
        const Project(id: 'tmp', deviceId: 'host', name: '部署临时', path: '/tmp', kind: ProjectKind.scratch),
        for (var i = 0; i < 6; i++) Project(id: 'p$i', deviceId: 'host', name: '空目录$i', path: '/部署/Repo$i'),
        const Project(id: 'named', deviceId: 'host', name: '部署工具', path: '/tools'),
      ]
      ..sessions = [
        session('a', title: '部署流程'),
        session('x', title: '部署记录', more: {'archived': true}),
      ]
      ..search = (_) async => _found([match('a', 'i', '先部署', '部署')]);
    final computers = await launch(tester, [hidden, shown], size: const Size(390, 1400));
    computers.view.computer = computers.all.last.host.id;
    await tester.pump();
    expect(rows(tester), ['部署流程']);
    await type(tester, '部署记录');
    await tester.show(find.text('已归档'));
    await type(tester, '部署');
    await tester.show(find.byType(MessageHitRow));
    await tester.show(find.text('已归档'));
    expect(rows(tester), ['部署流程', '部署工具', for (var i = 0; i < 5; i++) '空目录$i', '部署记录', '部署流程']);
    await tester.tapOn(find.text('再显示 1 个'));
    expect(find.text('/部署/Repo5'), findsOneWidget);
    await type(tester, '空目录 repo5');
    expect(rows(tester), ['空目录5']);
    await tester.tapOn(find.text('空目录5'));
    expect(find.byType(NewTaskPage), findsOneWidget);
    expect(computers.all.last.newTask.project?.id, 'p5');
  });

  testWidgets('标题很多时先列 6 条；能加载更早的，也能在一个对话里继续找', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [for (var i = 0; i < 30; i++) session('a$i', title: '部署 $i', updatedAt: 100 - i)]
      ..search = (command) async => switch (command) {
        SearchMessages(sessionId: 'a0') => _found([for (var i = 0; i < 4; i++) match('a0', 'm$i', '第 $i 次部署', '部署')]),
        SearchMessages(:final limit) => _found(
          [match('a0', 'm0', '第 0 次部署', '部署'), for (var i = 1; i < limit; i++) match('a$i', 'n$i', '别处 $i 部署', '部署')],
          more: limit < 40,
          inside: ['a0'],
        ),
      };
    await launch(tester, [desk], size: const Size(390, 5000));
    await type(tester, '部署');
    await tester.show(find.text('在这个对话里继续找'));
    expect(rows(tester), hasLength(26));
    await tester.tapOn(find.text('在这个对话里继续找'));
    await tester.show(find.textContaining('第 3 次部署'));
    expect(find.text('在这个对话里继续找'), findsNothing);
    final hits = [for (final row in tester.widgetList<MessageHitRow>(find.byType(MessageHitRow))) row.hit.match.itemId];
    expect(hits.take(5), ['m0', 'm1', 'm2', 'm3', 'n1']);
    await tester.tapOn(find.text('继续加载更早的'));
    await tester.waitFor(() => find.byType(MessageHitRow).evaluate().length == 43);
    expect(find.text('继续加载更早的'), findsNothing);
    expect(find.text('在这个对话里继续找'), findsNothing);
    await tester.tapOn(find.text('再显示 20 个'));
    expect(find.text('再显示 4 个'), findsOneWidget);
  });

  group('跳到消息', () {
    final chat = find.byType(SessionPage);
    Finder inChat(String text) => find.descendant(of: chat, matching: find.textContaining(text));

    /// 会话 s 有 [count] 条，最新的回复还没看过，搜到的是第 [at] 条。
    Future<FakeDesk> desk(WidgetTester tester, {int count = 700, int at = 3, String text = '很早说过的部署办法'}) async {
      final desk = await start(tester);
      desk
        ..sessions = [session('s', title: '长对话', updatedAt: 9)]
        ..activities = [activity('s', status: ExecutionStatus.completed, updatedAt: 1)]
        ..entities['s'] = [session('s', title: '长对话', updatedAt: 9), turn('t', ExecutionStatus.completed)]
        ..items['s'] = [for (var i = 0; i < count; i++) i == at ? user('u$i', text) : user('u$i', '第 $i 条')]
        ..search = (_) async => _found([match('s', 'u$at', '部署办法', '部署')]);
      return desk;
    }

    /// 配对时已有的结果都算看过，之后来一条新的。
    Future<void> unread(WidgetTester tester, FakeDesk desk, Computers computers) async {
      desk.push(activity('s', status: ExecutionStatus.completed, updatedAt: 9));
      await tester.waitFor(() => computers.all.single.unseen('s'));
    }

    void expectMarked(WidgetTester tester) {
      final mark = tester.getRect(find.byType(FoundMark));
      final view = tester.getRect(find.byType(TimelineView));
      expect(mark.top, inInclusiveRange(view.top + 40, view.bottom - 40));
    }

    testWidgets('很早的消息先加载再停过去，标出是哪条，不标已读；自己回到末尾才算', (tester) async {
      final fake = await desk(tester);
      final computers = await launch(tester, [fake]);
      await unread(tester, fake, computers);
      await type(tester, '部署');
      await tester.tapOn(find.byType(MessageHitRow));
      await tester.waitFor(() => find.byType(FoundMark).evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      expectMarked(tester);
      expect(inChat('很早说过的部署办法').hitTestable(), findsOneWidget);
      expect(fake.commands.whereType<GetSnapshot>().where((command) => command.before != null), hasLength(4));
      expect(computers.all.single.unseen('s'), isTrue);

      // 正看着旧消息时来了新内容，位置不变，也不算看过。
      final before = tester.getTopLeft(inChat('很早说过的部署办法'));
      fake.emit(added(2, agent('new', '新回复', status: ItemStatus.completed)));
      await tester.waitFor(() => computers.all.single.conversation('s').timeline!.item('new') != null);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getTopLeft(inChat('很早说过的部署办法')), before);
      expect(computers.all.single.unseen('s'), isTrue);

      await tester.tapOn(find.byTooltip('回到底部'));
      await tester.waitFor(() => !computers.all.single.unseen('s'));
    });

    testWidgets('停过去以后内容整份换新，重新找到那条，仍不标已读', (tester) async {
      final fake = await desk(tester);
      final computers = await launch(tester, [fake]);
      await unread(tester, fake, computers);
      await type(tester, '部署');
      await tester.tapOn(find.byType(MessageHitRow));
      await tester.waitFor(() => find.byType(FoundMark).evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      final first = computers.all.single.conversation('s').timeline;
      fake.emit(const SnapshotRequired(sessionId: 's', seq: 2));
      await tester.waitFor(() => computers.all.single.conversation('s').timeline != first);
      await tester.waitFor(() => find.byType(FoundMark).evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      expectMarked(tester);
      expect(computers.all.single.unseen('s'), isTrue);
    });

    testWidgets('普通打开后上翻，整份换新补取原位置，找不到也不标已读', (tester) async {
      final fake = await desk(tester, count: 50);
      final computers = await launch(tester, [fake]);
      await tester.tapOn(find.text('长对话'));
      await tester.show(inChat('第 49 条'));
      await tester.pump(const Duration(seconds: 1));
      await tester.drag(find.byType(TimelineView), const Offset(0, 900));
      await tester.pump(const Duration(seconds: 1));
      final reading = inChat('第 ').hitTestable().first;
      final text = tester.widget<Text>(reading);
      final line = inChat(text.data ?? text.textSpan!.toPlainText());
      final before = tester.getTopLeft(line);
      final conversation = computers.all.single.conversation('s');
      await unread(tester, fake, computers);
      Future<void> replace(Finder expected) async {
        final old = conversation.timeline;
        fake.emit(const SnapshotRequired(sessionId: 's', seq: 2));
        await tester.waitFor(() => conversation.timeline != old && expected.evaluate().isNotEmpty);
        await tester.pump(const Duration(seconds: 1));
        expect(computers.all.single.unseen('s'), isTrue);
      }

      fake.items['s']!.addAll([for (var i = 50; i < 310; i++) user('u$i', '第 $i 条')]);
      await replace(line);
      expect(tester.getTopLeft(line).dy, closeTo(before.dy, 2));
      expect(fake.commands.whereType<GetSnapshot>().where((command) => command.before != null), hasLength(2));
      fake.items['s'] = [user('u49', '第 49 条'), user('new', '还没看过')];
      await replace(inChat('第 49 条'));
      expect(inChat('第 49 条').hitTestable(), findsOneWidget);
    });

    testWidgets('从命中处翻到别处再换快照，停在新位置；回到底部后继续跟随', (tester) async {
      final fake = await desk(tester, count: 150);
      final computers = await launch(tester, [fake]);
      await unread(tester, fake, computers);
      await type(tester, '部署');
      await tester.tapOn(find.byType(MessageHitRow));
      await tester.show(find.byType(FoundMark));
      await tester.pump(const Duration(seconds: 1));
      await tester.drag(find.byType(TimelineView), const Offset(0, -1200));
      await tester.pump(const Duration(seconds: 1));
      final conversation = computers.all.single.conversation('s');
      final text = tester.widget<Text>(inChat('第 ').hitTestable().first);
      final line = inChat(text.data ?? text.textSpan!.toPlainText());
      final before = tester.getTopLeft(line);
      final old = conversation.timeline;
      fake.emit(const SnapshotRequired(sessionId: 's', seq: 2));
      await tester.waitFor(() => conversation.timeline != old && line.evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getTopLeft(line).dy, closeTo(before.dy, 2));
      expect(computers.all.single.unseen('s'), isTrue);
      await tester.tapOn(find.byTooltip('回到底部'));
      await tester.waitFor(() => !computers.all.single.unseen('s'));
      fake.items['s']!.add(user('new', '最后一条'));
      fake.emit(const SnapshotRequired(sessionId: 's', seq: 2));
      await tester.show(inChat('最后一条').hitTestable());
      expect(find.byTooltip('回到底部'), findsNothing);
    });

    testWidgets('长代码块深处的命中自动展开、定位并在代码正文里标记', (tester) async {
      final fake = await desk(tester, count: 40, at: 5);
      final code = [for (var i = 0; i < 80; i++) i == 70 ? 'print("部署");' : 'print($i);'].join('\n');
      fake.items['s']![5] = agent('u5', '```dart\n$code\n```', status: ItemStatus.completed);
      await launch(tester, [fake]);
      await type(tester, '部署');
      await tester.tapOn(find.byType(MessageHitRow));
      await tester.show(find.byType(FoundMark));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byTooltip('收起代码'), findsOneWidget);
      final mark = tester.renderObject<RenderFoundMark>(find.byType(FoundMark));
      final hit = MatrixUtils.transformRect(mark.getTransformTo(null), mark.hit!);
      expect(hit.top, inInclusiveRange(100, 600));
      final body = tester.widget<Text>(inChat('print("部署");'));
      final spans = (body.textSpan! as TextSpan).children!.whereType<TextSpan>();
      expect(spans.where((span) => span.style?.backgroundColor != null).map((span) => span.text).join(), '部署');
    });

    testWidgets('往前取失败时能重试，这期间不标已读', (tester) async {
      final fake = await desk(tester);
      var fail = true;
      fake.answer = (request) => switch (request.command) {
        GetSnapshot(before: _?) when fail => Error(
          requestId: request.requestId,
          error: const CommandError(code: 'InternalError', message: 'Request failed'),
        ),
        _ => null,
      };
      final computers = await launch(tester, [fake]);
      await unread(tester, fake, computers);
      await type(tester, '部署');
      await tester.tapOn(find.byType(MessageHitRow));
      await tester.show(find.text('更早的内容没有加载出来'));
      expect(computers.all.single.unseen('s'), isTrue);
      fail = false;
      await tester.tapOn(find.text('重试'));
      await tester.waitFor(() => find.byType(FoundMark).evaluate().isNotEmpty);
      expect(computers.all.single.unseen('s'), isTrue);
    });

    testWidgets('命中的内容在收起的长消息里时展开，并露出那个词', (tester) async {
      final long = [for (var i = 0; i < 80; i++) i == 70 ? '这一行写着部署' : '第 $i 行'].join('\n');
      final fake = await desk(tester, count: 40, at: 5, text: long);
      await launch(tester, [fake]);
      await type(tester, '部署');
      await tester.tapOn(find.byType(MessageHitRow));
      await tester.waitFor(() => find.byType(FoundMark).evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('收起', skipOffstage: false), findsOneWidget);
      final mark = tester.renderObject<RenderFoundMark>(find.byType(FoundMark));
      final hit = MatrixUtils.transformRect(mark.getTransformTo(null), mark.hit!);
      expect(hit.top, inInclusiveRange(100, 600));
    });

    testWidgets('合在一行里的回复只标命中的那条；分栏时接着点另一条，右栏跟着换', (tester) async {
      final fake = await desk(tester, count: 30);
      fake
        ..items['s'] = [
          for (var i = 0; i < 30; i++) user('u$i', '第 $i 条'),
          agent('r1', '先看一下', status: ItemStatus.completed),
          agent('r2', '第一次**部署**好了', status: ItemStatus.completed),
          for (var i = 30; i < 60; i++) user('u$i', '第 $i 条'),
        ]
        ..search = (_) async => _found([match('s', 'u4', '第 4 条', '第 4'), match('s', 'r2', '第一次**部署**好了', '部署')]);
      await launch(tester, [fake], size: const Size(1180, 820));
      await type(tester, '部署');
      await tester.waitFor(() => find.byType(MessageHitRow).evaluate().length == 2);
      await tester.tapOn(find.byType(MessageHitRow).last);
      await tester.waitFor(() => find.byType(FoundMark).evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      expectMarked(tester);
      Finder marked(String text) => find.descendant(of: find.byType(FoundMark), matching: find.textContaining(text));
      expect(marked('第一次部署好了'), findsOneWidget);
      expect(marked('先看一下'), findsNothing);
      expect(tester.renderObject<RenderFoundMark>(find.byType(FoundMark)).hit, isNotNull);
      final state = tester.state(chat);

      await tester.tapOn(find.byType(MessageHitRow).first);
      await tester.waitFor(() => marked('第 4 条').evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      expectMarked(tester);
      expect(tester.state(chat), same(state));
      expect(
        [for (final row in tester.widgetList<MessageHitRow>(find.byType(MessageHitRow))) row.selected],
        [true, false],
      );
    });
  });
}
