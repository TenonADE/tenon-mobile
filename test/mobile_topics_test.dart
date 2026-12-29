import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/line_icon.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

final _branch = find.byTooltip('从这里分叉');
final _fromHere = find.byTooltip('从这里开话题');
final _reply = agent('reply', '已经完成', status: ItemStatus.completed);
final _main = domo('s', title: '工作管家');
final _topic = session('new', title: '新建成功', more: {'topicOf': 's'});

Future<FakeDesk> _desk(WidgetTester tester, Session source) async {
  tester.usePhone();
  return (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!
    ..sessions = [source]
    ..coordinator = 'lead'
    ..collaboration = true
    ..fileSearch = true
    ..runtimes = [runtime('r')]
    ..entities['s'] = [turn('t', ExecutionStatus.completed)]
    ..items['s'] = [_reply];
}

UsageUpdated _usage(int used, {int seq = 1}) => UsageUpdated(
  sessionId: 's',
  seq: seq,
  runId: 'r',
  inputTokens: 1,
  outputTokens: 1,
  contextUsedTokens: used,
  contextLimitTokens: 100,
);

Session _current(WidgetTester tester) => tester.widget<SessionPage>(find.byType(SessionPage)).session;

void main() {
  testWidgets('更多里从零开话题，发送时才建，失败留草稿，重试沿用主对话并发出第一句', (tester) async {
    final desk = await _desk(tester, _main);
    var fail = true;
    desk.answer = (request) => switch (request.command) {
      OpenTopic() when fail => Error(
        requestId: request.requestId,
        error: const CommandError(code: 'Failed', message: '暂时无法创建'),
      ),
      OpenTopic() => Response(requestId: request.requestId, result: _topic),
      SendTurn() => Response(requestId: request.requestId, result: turn('first', ExecutionStatus.running)),
      _ => null,
    };
    final computers = await tester.openChat([desk], _fromHere);
    expect(
      tester.widget<LineIcon>(find.descendant(of: _fromHere, matching: find.byType(LineIcon))).icon,
      LineIcons.chatPlus,
    );
    final computer = computers.all.single;
    computer.newTask.text.text = '普通对话草稿';
    await tester.tapOn(find.byTooltip('更多'));
    final openTopicRow = find.ancestor(of: find.text('开话题'), matching: find.byType(InkWell));
    expect(
      tester.widget<LineIcon>(find.descendant(of: openTopicRow, matching: find.byType(LineIcon))).icon,
      LineIcons.chatPlus,
    );
    await tester.tapOn(find.text('开话题'));
    await tester.show(find.text('新话题'));
    await tester.waitFor(() => computer.newTopic(_main).runtime != null);
    expect(desk.commands.whereType<OpenTopic>(), isEmpty);
    // 命令和文件按主对话查，不用普通新对话选的项目和 Agent。
    await tester.enterText(find.byType(TextField), '/');
    await tester.waitFor(() => desk.commands.whereType<ListCommands>().isNotEmpty);
    expect(desk.commands.whereType<ListCommands>().last.toJson(), {'type': 'ListCommands', 'sessionId': 's'});
    await tester.enterText(find.byType(TextField), '@read');
    await tester.waitFor(() => desk.commands.whereType<SearchFiles>().isNotEmpty);
    expect(desk.commands.whereType<SearchFiles>().last.projectId, _main.projectId);
    await tester.enterText(find.byType(TextField), '先聊计划');
    await tester.tapOn(find.byTooltip('发送'));
    await tester.show(find.textContaining('暂时无法创建'));
    expect(find.text('先聊计划'), findsOneWidget);
    fail = false;
    await tester.tapOn(find.byTooltip('发送'));
    await tester.show(find.text('新建成功'));
    await tester.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    final opened = desk.commands.whereType<OpenTopic>().last;
    expect(opened.sessionId, 's');
    expect(opened.at, isNull);
    expect(opened.continueFrom, isNull);
    expect(opened.runtimeId, 'r');
    expect(opened.config?.permissionMode, PermissionMode.auto);
    expect(desk.commands.whereType<SendTurn>().single.text, '先聊计划');
    expect(desk.commands.whereType<CreateSession>(), isEmpty);
    expect(computer.newTask.text.text, '普通对话草稿');
    expect(computer.newTopic(_main).text.text, isEmpty);
  });

  testWidgets('Domo 回复中可从上轮开话题，点顶栏主对话名称回到原页', (tester) async {
    final desk = await _desk(tester, _main);
    desk.entities['s']!.add(turn('next', ExecutionStatus.running));
    desk.answer = (request) =>
        request.command is OpenTopic ? Response(requestId: request.requestId, result: _topic) : null;
    await tester.openChat([desk], _fromHere);
    expect(_branch, findsNothing);
    await tester.tapOn(_fromHere);
    await tester.show(find.text('新建成功'));
    expect(desk.commands.whereType<OpenTopic>().single.at!.toJson(), {'kind': 'item', 'id': 'reply'});
    await tester.pump(const Duration(seconds: 1));
    await tester.tapOn(find.text('工作管家'));
    expect(_current(tester).id, 's');
    await tester.show(_fromHere);
  });

  testWidgets('普通对话从最后一条已完成回复分叉，连点和断线核对只用一个请求 ID', (tester) async {
    final desk = await _desk(tester, session('s'));
    desk.items['s']!.insert(0, agent('before', '早一条', status: ItemStatus.completed));
    final ids = <String>[];
    desk.answer = (request) {
      if (request.command is! ForkSession) return null;
      ids.add(request.requestId);
      if (ids.length > 1) {
        return Response(
          requestId: request.requestId,
          result: session('branch', title: '分叉成功'),
        );
      }
      Future.microtask(desk.host.sockets.last.close);
      return const Pong();
    };
    await tester.openChat([desk], _branch);
    await tester.tap(_branch);
    await tester.tap(_branch);
    await tester.show(find.text('分叉成功'));
    expect(ids, hasLength(2));
    expect(ids.toSet(), hasLength(1));
    expect(desk.commands.whereType<ForkSession>().first.at.toJson(), {'kind': 'item', 'id': 'reply'});
  });

  testWidgets('分叉失败给原因，仍在原对话，再次提交后离开不会被拉回', (tester) async {
    final desk = await _desk(tester, session('s'));
    String? waiting;
    desk.answer = (request) {
      if (request.command is! ForkSession) return null;
      if (desk.commands.whereType<ForkSession>().length == 1) {
        return Error(
          requestId: request.requestId,
          error: const CommandError(code: 'InvalidForkPoint', message: '回复不可用'),
        );
      }
      waiting = request.requestId;
      return const Pong();
    };
    final computers = await tester.openChat([desk], _branch);
    await tester.tapOn(_branch);
    await tester.show(find.textContaining('回复不可用'));
    expect(_current(tester).id, 's');
    await tester.tapOn(_branch);
    await tester.waitFor(() => waiting != null);
    await tester.tapOn(find.byTooltip('返回'));
    desk.send(Response(requestId: waiting!, result: session('late')));
    await tester.waitFor(() => !computers.all.single.branching('s'));
    expect(find.byType(SessionPage), findsNothing);
  });

  testWidgets('从回复开话题途中断线，连上后只核对原请求', (tester) async {
    final desk = await _desk(tester, _main);
    final ids = <String>[];
    desk.answer = (request) {
      if (request.command is! OpenTopic) return null;
      ids.add(request.requestId);
      if (ids.length > 1) return Response(requestId: request.requestId, result: _topic);
      Future.microtask(desk.host.sockets.last.close);
      return const Pong();
    };
    await tester.openChat([desk], _fromHere);
    await tester.tap(_fromHere);
    await tester.tap(_fromHere);
    await tester.show(find.text('新建成功'));
    expect(ids, hasLength(2));
    expect(ids.toSet(), hasLength(1));
  });

  testWidgets('主对话已归档，点话题顶栏仍能打开它', (tester) async {
    final desk = await _desk(tester, session('s', more: {'topicOf': 'archived'}));
    desk.sessions.add(Session.fromJson({...domo('archived', title: '原来的管家').toJson(), 'archived': true}));
    await tester.openChat([desk], find.text('已经完成'));
    await tester.tapOn(find.text('Domo'));
    await tester.show(find.text('原来的管家'));
    expect(desk.commands.whereType<ListSessions>().last.includeArchived, isTrue);
  });

  testWidgets('旧版电脑不支持续开时给出原因，关闭提醒不发送命令', (tester) async {
    final desk = await _desk(tester, session('s', more: {'topicOf': 'main'}));
    desk.topics = false;
    desk.usage['s'] = _usage(80);
    await tester.openChat([desk], find.text('请先更新电脑上的 Tenon 再开话题'));
    await tester.tapOn(find.text('开新话题并归档当前'));
    expect(desk.commands.whereType<OpenTopic>(), isEmpty);
    await tester.tapOn(find.byTooltip('关闭'));
    expect(find.text('开新话题'), findsNothing);
  });

  testWidgets('失败的回复只提供复制，离线隐藏分叉入口', (tester) async {
    final desk = await _desk(tester, session('s'));
    desk.items['s'] = [agent('failed', '只写一半', status: ItemStatus.failed)];
    await tester.openChat([desk], find.text('只写一半'));
    expect(_branch, findsNothing);
    await tester.waitFor(() => desk.credited.contains('s'));
    desk.emit(ItemAdded(sessionId: 's', seq: 2, item: _reply));
    await tester.show(_branch);
    desk.cut();
    await tester.waitFor(() => _branch.evaluate().isEmpty);
  });

  testWidgets('普通对话忙时、只读和旧版 Domo 不提供分出操作', (tester) async {
    final desk = await _desk(tester, session('s'));
    desk.entities['s']!.add(turn('next', ExecutionStatus.running));
    final computers = await tester.openChat([desk], find.text('已经完成'));
    expect(_branch, findsNothing);
    await tester.waitFor(() => desk.credited.contains('s'));
    desk.emit(const TurnEnded(sessionId: 's', seq: 2, turnId: 'next', status: EndStatus.completed));
    await tester.show(_branch);
    desk.changeSessions([
      session('s', more: {'readOnly': true}),
    ]);
    await tester.waitFor(() => _branch.evaluate().isEmpty);
    desk.changeSessions([_main]);
    await tester.show(_fromHere);
    desk.topics = false;
    await tester.runAsync(desk.host.sockets.last.close);
    await tester.waitFor(() => !computers.all.single.client.supports((f) => f.topics));
    expect(_fromHere, findsNothing);
    await tester.tapOn(find.byTooltip('更多'));
    expect(find.text('开话题'), findsNothing);
  });

  testWidgets('短断线保留 Domo 上下文提醒，不能整理', (tester) async {
    final desk = await _desk(tester, _main);
    desk.settings = const PeerFeatures(contextRefresh: true);
    desk.answer = (request) => request.command is GetContextStatus
        ? Response(
            requestId: request.requestId,
            result: const ContextStatus(sessionId: 's', canRefresh: true, suggestRefresh: true, autoRefresh: false),
          )
        : null;
    final computers = await tester.openChat([desk], find.text('上下文快满了'));
    desk.cut();
    await tester.waitFor(() => computers.all.single.buffering);
    expect(find.text('上下文快满了'), findsOneWidget);
    expect(find.text('连上电脑后才能整理'), findsNothing);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, '整理上下文')).onPressed, isNull);
    await tester.waitOffline();
    expect(find.text('连上电脑后才能整理'), findsOneWidget);
  });

  testWidgets('短断线保留话题上下文提醒，不能续开', (tester) async {
    final desk = await _desk(tester, session('s', more: {'topicOf': 'main'}));
    desk.usage['s'] = _usage(80);
    final computers = await tester.openChat([desk], find.text('这个话题的上下文快满了'));
    desk.cut();
    await tester.waitFor(() => computers.all.single.buffering);
    expect(find.text('连上电脑后才能提交。'), findsNothing);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, '开新话题')).onPressed, isNull);
  });

  testWidgets('Domo 按电脑建议提醒，子 Agent 结束后才能整理，整理后重读', (tester) async {
    final desk = await _desk(tester, _main);
    const child = SubagentItem(id: 'sub', turnId: 't', status: ItemStatus.running, childSessionId: 'child', task: '检查');
    desk.items['s']!.add(child);
    desk.settings = const PeerFeatures(contextRefresh: true);
    desk.answer = (request) => request.command is GetContextStatus
        ? Response(
            requestId: request.requestId,
            result: ContextStatus(
              sessionId: 's',
              canRefresh: true,
              suggestRefresh: desk.commands.whereType<RefreshContext>().isEmpty,
              autoRefresh: false,
            ),
          )
        : null;
    await tester.openChat([desk], find.text('上下文快满了'));
    await tester.show(find.text('等子 Agent 做完后再整理'));
    await tester.tapOn(find.text('整理上下文'));
    expect(desk.commands.whereType<RefreshContext>(), isEmpty);
    await tester.waitFor(() => desk.credited.contains('s'));
    desk.emit(
      ItemUpdated(sessionId: 's', seq: 2, item: SubagentItem.fromJson({...child.toJson(), 'status': 'completed'})),
    );
    await tester.waitFor(() => find.text('等子 Agent 做完后再整理').evaluate().isEmpty);
    await tester.tapOn(find.text('整理上下文'));
    await tester.waitFor(() => desk.commands.whereType<GetContextStatus>().length == 2);
    expect(desk.commands.whereType<RefreshContext>().single.sessionId, 's');
    expect(find.text('上下文快满了'), findsNothing);
  });

  for (final archive in [false, true]) {
    testWidgets('话题 80% 才提醒，不能再分出，接着开新话题，归档当前 $archive', (tester) async {
      final desk = await _desk(tester, session('s', more: {'topicOf': 'main'}));
      desk.sessions.add(domo('main', title: '主管'));
      desk.usage['s'] = _usage(79);
      desk.answer = (request) => request.command is OpenTopic
          ? Response(
              requestId: request.requestId,
              result: session('next', title: '接着聊', more: {'topicOf': 'main'}),
            )
          : null;
      await tester.openChat([desk], find.text('已经完成'));
      expect(_branch, findsNothing);
      expect(_fromHere, findsNothing);
      expect(find.text('开新话题'), findsNothing);
      await tester.waitFor(() => desk.credited.contains('s'));
      desk.emit(_usage(80, seq: 2));
      await tester.show(find.text('这个话题的上下文快满了'));
      await tester.tapOn(find.text(archive ? '开新话题并归档当前' : '开新话题'));
      await tester.show(find.text('接着聊'));
      final command = desk.commands.whereType<OpenTopic>().single;
      expect(command.sessionId, 'main');
      expect(command.continueFrom, 's');
      expect(command.archivePrevious, archive ? true : null);
      expect(desk.commands.whereType<GetContextStatus>(), isEmpty);
    });
  }

  testWidgets('话题忙时说明原因，关闭后用量更新不再提醒', (tester) async {
    final desk = await _desk(tester, session('s', more: {'topicOf': 'main'}));
    desk.usage['s'] = _usage(90);
    desk.entities['s']!.add(turn('next', ExecutionStatus.running));
    final computers = await tester.openChat([desk], find.textContaining('这个话题还在进行中'));
    await tester.tapOn(find.text('开新话题'));
    expect(desk.commands.whereType<OpenTopic>(), isEmpty);
    await tester.tapOn(find.byTooltip('关闭'));
    await tester.waitFor(() => desk.credited.contains('s'));
    desk.emit(_usage(95, seq: 2));
    await tester.waitFor(() => computers.all.single.conversation('s').timeline?.context?.used == 95);
    expect(find.text('开新话题'), findsNothing);
  });
}
