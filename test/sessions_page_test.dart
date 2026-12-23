import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';

void main() {
  testWidgets('显示标题、项目、状态和连接状态，并随推送和列表变化更新', (tester) async {
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..sessions = [
        session('a', title: '整理下载文件夹'),
        session('b', title: '写周报', projectId: 'tmp'),
        session('c', title: '内部步骤', parent: 'a'),
      ]
      ..activities = [activity('a', status: ExecutionStatus.running)];
    final computers = await tester.pairWith([desk]);
    await tester.pumpWidget(TenonApp(computers));

    await tester.show(find.text('进行中'));
    expect(find.text('已连接 书房的 Mac'), findsOneWidget);
    expect(find.text('整理下载文件夹'), findsOneWidget);
    expect(find.text('tenon'), findsOneWidget);
    expect(find.text('无项目'), findsOneWidget);
    expect(find.text('还没开始'), findsOneWidget);
    expect(find.text('内部步骤'), findsNothing);

    desk.push(activity('a', status: ExecutionStatus.failed));
    await tester.show(find.text('出错了'));

    desk.changeSessions([session('a', title: '整理下载文件夹', pinned: true), session('d', title: '新任务')]);
    await tester.show(find.text('新任务'));
    expect(find.text('置顶'), findsOneWidget);
    expect(find.text('写周报'), findsNothing);

    await tester.runAsync(() async {
      await desk.host.close();
      await desk.host.sockets.last.close();
    });
    await tester.show(find.textContaining('正在重连'));
    expect(find.text('出错了 · 连不上'), findsOneWidget);
    expect(find.text('还没开始 · 连不上'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    computers.dispose();
  });

  testWidgets('电脑不能分页时，打开任务提示升级那台电脑，不取内容', (tester) async {
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..paging = false
      ..sessions = [session('a', title: '写周报')];
    final computers = await tester.pairWith([desk]);
    await tester.pumpWidget(TenonApp(computers));
    await tester.tapOn(find.text('写周报'));
    await tester.show(find.text('书房的 Mac 上的 Tenon 版本太旧，手机打不开这个任务。请升级那台电脑上的 Tenon。'));
    expect(desk.commands.where((command) => command is GetSnapshot || command is Subscribe), isEmpty);
    await tester.pumpWidget(const SizedBox());
    computers.dispose();
  });

  testWidgets('App 切到后台再回来时，立即向电脑确认连接', (tester) async {
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..heartbeat = true
      ..sessions = [session('a', title: '写周报')];
    final computers = await tester.pairWith([desk]);
    await tester.pumpWidget(TenonApp(computers));
    await tester.show(find.text('写周报'));
    expect(desk.pings, 0);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.waitFor(() => desk.pings == 1);
    await tester.pumpWidget(const SizedBox());
    computers.dispose();
  });
}
