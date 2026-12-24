import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

void main() {
  Future<FakeDesk> start(WidgetTester tester) async => (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start();
  }))!;

  Future<Computers> launch(WidgetTester tester, FakeDesk desk) async {
    tester.usePhone();
    final computers = await tester.pairWith([desk]);
    await tester.pumpWidget(TenonApp(computers));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      await tester.runAsync(desk.host.close);
    });
    return computers;
  }

  /// 磁盘上这台电脑的草稿。计时可能走测试时钟或真实时钟，都等过了停顿时间再读。
  Future<Object?> saved(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 400));
    final text = await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      return const FlutterSecureStorage().read(key: 'drafts');
    });
    final all = jsonDecode(text ?? '{}') as Map<String, Object?>;
    return all.values.firstOrNull ?? const <String, Object?>{};
  }

  /// 断网，重连的请求一直没有回音。返回恢复的函数。
  void Function() cut(FakeDesk desk) {
    final answer = desk.host.onMessage;
    desk.host.onMessage = (_, _) {};
    desk.host.sockets.last.close();
    return () {
      desk.host.onMessage = answer;
      desk.host.sockets.last.close();
    };
  }

  testWidgets('断网后列表和打开过的任务保留内容，能写不能发，恢复后更新', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [session('a', title: '写周报'), session('b', title: '订机票')]
      ..items['a'] = [agent('m', '第一版写好了', status: ItemStatus.completed)];
    await launch(tester, desk);
    await tester.tapOn(find.text('写周报'));
    await tester.show(find.text('第一版写好了'));
    final restore = cut(desk);
    await tester.show(find.textContaining('正在重连'));
    expect(find.text('第一版写好了'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '再短一点');
    await tester.pump();
    IconButton send() => tester.widget(find.widgetWithIcon(IconButton, Icons.arrow_upward));
    expect(send().onPressed, isNull);

    // 离开再回来，内容和草稿都在。
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.text('还没开始 · 连不上'), findsNWidgets(2));
    await tester.tapOn(find.text('写周报'));
    expect(find.text('第一版写好了'), findsOneWidget);
    expect(find.text('再短一点'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));

    // 没打开过的没有内容可看。
    await tester.tapOn(find.text('订机票'));
    expect(find.text('连上后才能看到这个任务的内容。'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));

    await tester.tapOn(find.text('写周报'));
    desk
      ..sessions = [session('a', title: '写月报')]
      ..items['a'] = [agent('m', '第二版写好了', status: ItemStatus.completed)];
    restore();
    await tester.show(find.text('第二版写好了'));
    await tester.show(find.text('写月报'));
    expect(find.text('第一版写好了'), findsNothing);
    expect(find.text('再短一点'), findsOneWidget);
    expect(send().onPressed, isNotNull);
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    expect(await saved(tester), {'a': '再短一点'});
  });

  testWidgets('重启后草稿还在，发出后删除', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [session('a', title: '写周报')]
      ..answer = (request) => request.command is SendTurn
          ? Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running))
          : null;
    final first = await launch(tester, desk);
    first.all.single.newTask.text.text = '新任务的话';
    first.all.single.conversation('a').draft.text = '再短一点';
    expect(await saved(tester), {'new': '新任务的话', 'a': '再短一点'});
    await tester.pumpWidget(const SizedBox());

    final again = (await tester.runAsync(Computers.load))!;
    addTearDown(again.dispose);
    await tester.pumpWidget(TenonApp(again));
    expect(again.all.single.newTask.text.text, '新任务的话');
    await tester.tapOn(find.text('写周报'));
    expect(find.text('再短一点'), findsOneWidget);
    await tester.waitFor(() => again.all.single.conversation('a').canSend);
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => again.all.single.conversation('a').draft.text.isEmpty);
    expect(await saved(tester), {'new': '新任务的话'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('任务不再列出时删除它的草稿，移除电脑时全部删除', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('a', title: '写周报'), session('b', title: '订机票')];
    final computers = await launch(tester, desk);
    final computer = computers.all.single;
    await tester.show(find.text('写周报'));
    for (final id in ['a', 'b']) {
      computer.conversation(id).draft.text = '草稿 $id';
    }
    computer.newTask.text.text = '新任务的话';
    expect(await saved(tester), hasLength(3));

    desk.changeSessions([session('b', title: '订机票')]);
    await tester.waitFor(() => find.text('写周报').evaluate().isEmpty);
    expect(await saved(tester), {'b': '草稿 b', 'new': '新任务的话'});
    // 恢复归档后从空的开始。
    expect(computer.conversation('a').draft.text, isEmpty);

    await tester.runAsync(() => computers.remove(computer));
    expect(await saved(tester), isEmpty);
  });
}
