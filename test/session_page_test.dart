import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/dial.dart' show Transport;
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/timeline.dart';
import 'package:tenon_mobile/ui/background_bar.dart';
import 'package:tenon_mobile/ui/task_row.dart' show BackgroundDots;
import 'package:tenon_mobile/ui/brief.dart';
import 'package:tenon_mobile/ui/delegation_brief.dart';
import 'package:tenon_mobile/ui/card.dart';
import 'package:tenon_mobile/ui/item_rows.dart';
import 'package:tenon_mobile/ui/reply_card.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/step_rows.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_mobile/ui/wall.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_relay.dart';
import 'items.dart';
import 'line_icons.dart';

/// 一台带着会话 `s` 的电脑。
Future<FakeDesk> start(WidgetTester tester, {double height = 844, String name = '书房的 Mac'}) async {
  tester.usePhone();
  tester.view.physicalSize = Size(390 * 3, height * 3);
  final desk = (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start(name: name);
  }))!;
  return desk..sessions = [session('s', title: '主对话')];
}

/// 卡片开头的一行说明。各段之间的点前面是不换行的空格。
Finder _notes(String text) => find.text(text.replaceAll(' · ', '\u00a0· '));

/// 其他对话、插件或委派的任务发来的消息。
UserMessageItem _incoming(String id, String text, Map<String, Object?> origin) =>
    UserMessageItem.fromJson({...user(id, text).toJson(), 'origin': origin});

/// 其他对话写进来的一轮，例如话题的第一句。
UserMessageItem _replyFrom(String id, String text, String from) =>
    UserMessageItem.fromJson({...user(id, text).toJson(), 'replyFrom': from});

WallPainter _wall(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(
              find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is WallPainter),
            )
            .painter!
        as WallPainter;

void main() {
  Session active(List<BackgroundTask> tasks) => session(
    's',
    title: '主对话',
    more: {'background': true, if (tasks.isNotEmpty) 'backgroundTasks': tasks.map((task) => task.toJson()).toList()},
  );
  final since = DateTime.now().millisecondsSinceEpoch - 8000;
  final build = BackgroundTask(
    id: 'b',
    kind: BackgroundTaskKind.command,
    name: '构建客户端',
    startedAt: since,
    stoppable: true,
  );
  final child = BackgroundTask(
    id: 'a',
    kind: BackgroundTaskKind.subagent,
    name: '检查代码',
    startedAt: since - 1000,
    stoppable: true,
    childSessionId: 'c',
  );
  Finder bar(String text) => find.descendant(of: find.byType(BackgroundBar), matching: find.text(text));

  testWidgets('后台任务展开按开始时间排列，停止失败恢复，成功等清单移除，子对话可进入', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions.add(session('c', parent: 's'))
      ..entities['s'] = [
        active([build, child]),
        turn('t', ExecutionStatus.running),
      ]
      ..items['c'] = [agent('report', '检查中')];
    final header = bar('2 项在后台运行');
    await tester.openChat([desk], header);
    expect(bar('检查代码'), findsNothing);
    await tester.tapOn(header);
    expect(tester.getTopLeft(bar('检查代码')).dy, lessThan(tester.getTopLeft(bar('构建客户端')).dy));
    final stop = find.byTooltip('停止 构建客户端');
    expect(tester.getSize(stop), const Size.square(44));
    desk.answer = (request) => request.command is StopBackgroundTask
        ? Error(
            requestId: request.requestId,
            error: const CommandError(code: 'Failed', message: '命令无法停止'),
          )
        : null;
    await tester.tap(stop);
    await tester.pump();
    expect(bar('正在停止'), findsOneWidget);
    await tester.show(find.textContaining('命令无法停止'));
    expect(bar('正在停止'), findsNothing);
    desk.answer = null;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapOn(stop);
    await tester.waitFor(() => desk.commands.whereType<StopBackgroundTask>().length == 2);
    expect(desk.commands.whereType<StopBackgroundTask>().map((c) => c.taskId), ['b', 'b']);
    expect(desk.commands.whereType<CancelTurn>(), isEmpty);
    expect(bar('正在停止'), findsOneWidget);
    desk.emit(SessionUpdated(sessionId: 's', seq: 2, session: active([child])));
    await tester.waitFor(() => header.evaluate().isEmpty);
    expect(bar('构建客户端'), findsNothing);
    await tester.tapOn(bar('检查代码'));
    await tester.show(find.text('检查中'));
  });

  testWidgets('后台任务合并分页外委派，排队和等输入显示状态，已回报移除', (tester) async {
    final desk = await start(tester);
    desk.items['s'] = [_delegation(state: 'queued'), for (var i = 0; i < 55; i++) user('u$i', '消息 $i')];
    await tester.openChat([desk], bar('跑测试'));
    await tester.waitFor(() => desk.credited.contains('s'));
    expect(bar('排队中'), findsOneWidget);
    expect(find.byTooltip('停止 跑测试'), findsNothing);
    desk.emit(
      ItemUpdated(
        sessionId: 's',
        seq: 2,
        item: _delegation(state: 'awaiting_input'),
      ),
    );
    await tester.show(bar('等待输入'));
    desk.emit(
      ItemUpdated(
        sessionId: 's',
        seq: 3,
        item: _delegation(state: 'reported'),
      ),
    );
    await tester.waitFor(() => bar('跑测试').evaluate().isEmpty);
  });

  testWidgets('后台任务里的委派可进入，不能单停的命令没有按钮，离线收成项数', (tester) async {
    final desk = await start(tester);
    final fixed = BackgroundTask(
      id: 'x',
      kind: BackgroundTaskKind.command,
      name: '启动预览',
      startedAt: since,
      stoppable: false,
    );
    desk
      ..sessions.add(session('c', title: '子对话'))
      ..entities['s'] = [
        active([fixed]),
      ]
      ..items['s'] = [
        _delegation(more: {'childSessionId': 'c'}),
      ]
      ..items['c'] = [agent('report', '子对话的回复')];
    final header = bar('2 项在后台运行');
    await tester.openChat([desk], header);
    expect(find.byType(BackgroundDots), findsOneWidget);
    await tester.tapOn(header);
    expect(find.byTooltip('停止 启动预览'), findsNothing);
    expect(find.byTooltip('停止 跑测试'), findsNothing);
    await tester.tapOn(bar('跑测试'));
    await tester.show(find.text('子对话的回复'));
    Navigator.of(tester.element(find.text('子对话的回复'))).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    desk.cut();
    await tester.waitOffline();
    await tester.show(bar('上次同步时，2 项还在运行'));
    expect(bar('启动预览'), findsNothing);
  });

  testWidgets('后台任务旧版只有标志，断线时单项只显示最后同步的名称', (tester) async {
    final desk = await start(tester);
    desk.entities['s'] = [active([])];
    await tester.openChat([desk], bar('后台还在运行'));
    await tester.waitFor(() => desk.credited.contains('s'));
    desk.emit(SessionUpdated(sessionId: 's', seq: 2, session: active([build])));
    await tester.show(find.byTooltip('停止 构建客户端'));
    desk.cut();
    await tester.waitOffline();
    await tester.show(bar('上次同步时，构建客户端还在运行'));
    expect(find.byTooltip('停止 构建客户端'), findsNothing);
  });

  testWidgets('背景上铺压印，换浓淡时跟着换，纯色和图片背景不显示', (tester) async {
    final desk = await start(tester);
    desk.items['s'] = [user('u', '你好'), agent('a', '在')];
    final computers = await tester.openChat([desk], find.text('在'));
    final appearance = computers.appearance;
    await tester.waitFor(() => _wall(tester).joint != null);
    final soft = _wall(tester).joint!;
    // 按屏幕像素画好再平铺，滚动时用的是同一张图。
    expect((soft.width, soft.height), (1680, 1680));
    await tester.drag(find.byType(TimelineView), const Offset(0, 50));
    await tester.pump();
    expect(_wall(tester).joint, same(soft));

    appearance.tone = Tone.strong;
    await tester.waitFor(() => _wall(tester).joint != soft);
    appearance.backdrop = Backdrop.plain;
    await tester.pumpAndSettle();
    expect(_wall(tester).joint, isNull);

    final folder = Directory.systemTemp.createTempSync('tenon-wall');
    addTearDown(() => folder.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
    await tester.runAsync(() => appearance.useImage(pixel));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is WallPainter), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('输入框嵌在托盘里，320 宽加最大字号放得下，按钮不小于 44，没写字时是停止', (tester) async {
    final desk = await start(tester);
    tester.view.physicalSize = const Size(320 * 3, 844 * 3);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    desk
      ..entities['s'] = [turn('t', ExecutionStatus.running)]
      ..items['s'] = [agent('a', '在')];
    final computers = await tester.openChat([desk], find.text('在'));
    computers.appearance.step = TextStep.large;
    expect(tester.getSize(find.byTooltip('停止')), const Size.square(44));
    await tester.enterText(find.byType(TextField), '继续');
    await tester.pump();
    expect(find.byTooltip('停止'), findsNothing);
    final input = find.ancestor(of: find.byType(TextField), matching: find.byType(CardBox));
    final [inner, tray] = [for (final card in input.evaluate()) card.size!];
    // 上下各 4，加上一行权限和用量。
    expect(tray.height - inner.height, 8 + 44);
    expect(inner.width, greaterThan(150));
    for (final label in ['添加', '插话']) {
      expect(tester.getSize(find.byTooltip(label)), const Size.square(44));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('插件唤醒和话题交回单独成卡，插件唤醒的那一轮里的插话仍是我的消息', (tester) async {
    final desk = await start(tester);
    desk
      ..entities['s'] = [
        Turn.fromJson({
          ...turn('w', ExecutionStatus.completed).toJson(),
          'origin': {'kind': 'plugin', 'pluginId': 'lead'},
        }),
      ]
      ..items['s'] = [
        agent('a', '上一轮'),
        user('wake', '有任务做完了', turnId: 'w'),
        agent('b', '看一下结果', turnId: 'w'),
        user('steer', '先别急', turnId: 'w'),
        agent('c', '好', turnId: 'w'),
        _result('用第二个方案'),
        agent('d', '收到', turnId: 'x'),
      ];
    await tester.openChat([desk], find.text('收到'));
    final all = tester.cards();
    expect(all, hasLength(6));
    expect(all[1], contains('有任务做完了'));
    expect(
      [all[2], all[3], all[5]],
      [
        ['看一下结果'],
        ['好'],
        ['收到'],
      ],
    );
    expect(find.descendant(of: find.byType(Bubble), matching: find.text('先别急')), findsOneWidget);
  });

  group('顶栏的计划', () {
    PlanItem steps(ItemStatus second) =>
        plan('p', {'核对用例': ItemStatus.completed, '跑测试': second, '写说明': ItemStatus.pending});
    Finder button(String label) => find.bySemanticsLabel(RegExp(RegExp.escape(label)));

    Future<FakeDesk> open(WidgetTester tester) async {
      final desk = await start(tester);
      desk
        ..entities['s'] = [turn('t', ExecutionStatus.running)]
        ..items['s'] = [agent('a', '开始'), steps(ItemStatus.running)];
      await tester.openChat([desk], find.text('开始'));
      await tester.waitFor(() => desk.credited.contains('s'));
      return desk;
    }

    testWidgets('写做完几步和正在做的一步，随步骤更新，点开看全部，正常结束后弹层关掉，换回项目和电脑', (tester) async {
      final desk = await open(tester);
      expect(find.text('主对话'), findsOneWidget);
      expect(find.text('1/3 · 跑测试'), findsOneWidget);
      expect(button('计划，已完成 1/3，进行中 · 跑测试'), findsOneWidget);
      expect(find.text('书房的 Mac'), findsNothing);

      await tester.tapOn(find.text('1/3 · 跑测试'));
      final sheet = find.byType(BottomSheet);
      Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));
      for (final text in ['计划 1/3', '核对用例', '跑测试', '写说明', '书房的 Mac']) {
        expect(inSheet(text), findsOneWidget, reason: text);
      }
      desk.emit(updated(2, steps(ItemStatus.completed)));
      await tester.show(inSheet('计划 2/3'));
      expect(find.text('2/3 · 写说明'), findsOneWidget);

      desk.emit(ended(3, 't'));
      await tester.waitFor(() => find.text('2/3 · 写说明').evaluate().isEmpty);
      await tester.waitFor(() => sheet.evaluate().isEmpty);
      expect(find.text('书房的 Mac'), findsOneWidget);
      expect(find.byType(SessionPage), findsOneWidget);
    });

    testWidgets('弹层里失败的计划在下一轮开始时关掉，用户同时自己关了也不多退一页', (tester) async {
      final desk = await open(tester);
      await tester.tapOn(find.text('1/3 · 跑测试'));
      final sheet = find.byType(BottomSheet);
      desk.emit(ended(2, 't', status: EndStatus.failed));
      await tester.show(find.text('1/3 · 失败'));
      expect(sheet, findsOneWidget);
      desk.emit(started(3, 'n'));
      await tester.waitFor(() => sheet.evaluate().isEmpty);
      expect(find.text('书房的 Mac'), findsOneWidget);

      desk.emit(added(4, plan('p2', {'重跑': ItemStatus.running}, turnId: 'n')));
      await tester.show(find.text('0/1 · 重跑'));
      await tester.tapOn(find.text('0/1 · 重跑'));
      expect(find.descendant(of: sheet, matching: find.text('计划 0/1')), findsOneWidget);
      Navigator.pop(tester.element(sheet));
      desk.emit(ended(5, 'n'));
      await tester.waitFor(() => find.text('0/1 · 重跑').evaluate().isEmpty && sheet.evaluate().isEmpty);
      expect(find.byType(SessionPage), findsOneWidget);
    });

    testWidgets('出错如实写，断线时写未同步', (tester) async {
      final desk = await open(tester);
      final restore = desk.cut();
      await tester.waitOffline();
      await tester.show(find.text('1/3 · 未同步'));
      expect(button('计划，已完成 1/3，上次同步时仍在进行，当前状态未知'), findsOneWidget);
      restore();
      await tester.show(find.text('1/3 · 跑测试'));
      await tester.waitFor(() => desk.credited.contains('s'));
      desk.emit(ended(2, 't', status: EndStatus.failed));
      await tester.show(find.text('1/3 · 失败'));
    });

    testWidgets('窄屏大字号下标题不被计划挤短', (tester) async {
      final desk = await start(tester);
      tester.view.physicalSize = const Size(360 * 3, 844 * 3);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      desk
        ..entities['s'] = [turn('t', ExecutionStatus.running)]
        ..items['s'] = [agent('a', '开始'), steps(ItemStatus.running)];
      await tester.openChat([desk], find.text('1/3 · 跑测试'));
      final title = tester.getSize(find.text('主对话'));
      await tester.waitFor(() => desk.credited.contains('s'));
      desk.emit(ended(2, 't'));
      await tester.show(find.text('书房的 Mac'));
      expect(tester.getSize(find.text('主对话')), title);
      expect(tester.takeException(), isNull);
    });
  });

  group('进行中的输入框', () {
    /// 对话 `s` 正在进行，它的 Agent 是 `r`。
    Future<FakeDesk> running(WidgetTester tester, List<Runtime> runtimes, {bool asking = false}) async {
      final desk = await start(tester);
      desk
        ..runtimes = runtimes
        ..entities['s'] = [turn('t', ExecutionStatus.running)]
        ..items['s'] = [agent('a', '开始'), if (asking) batch('q')];
      return desk;
    }

    testWidgets('Agent 不支持插话时点发送排队，正常结束后自动发', (tester) async {
      final desk = await running(tester, [runtime('r')]);
      await tester.openChat([desk], find.text('排队发送，这一轮结束后自动发出'));
      await tester.enterText(find.byType(TextField), '再快点');
      await tester.tapOn(find.byTooltip('排队'));
      expect(find.byTooltip('停止'), findsOneWidget);
      expect(find.byTooltip('放回输入框修改'), findsOneWidget);
      expect(find.text('马上说'), findsNothing);
      expect(desk.commands.whereType<SendTurn>(), isEmpty);
      desk.emit(ended(2, 't'));
      await tester.waitFor(() => desk.commands.any((command) => command is SendTurn));
      expect(desk.commands.whereType<SendTurn>().single.text, '再快点');
      expect(desk.commands.whereType<SteerTurn>(), isEmpty);
    });

    for (final (name, runtimes) in [
      ('支持插话', [runtime('r', steer: true)]),
      ('还没读到能力', <Runtime>[]),
    ]) {
      testWidgets('$name时照常插话', (tester) async {
        final desk = await running(tester, runtimes);
        await tester.openChat([desk], find.text('想到什么直接说，Agent 马上调整'));
        await tester.enterText(find.byType(TextField), '再快点');
        await tester.tapOn(find.byTooltip('插话'));
        await tester.waitFor(() => desk.commands.any((command) => command is SteerTurn));
      });
    }

    testWidgets('用其他电脑上的 Agent 时看那台电脑的能力', (tester) async {
      final desk = await running(tester, [runtime('r', steer: true)]);
      final other = (await tester.runAsync(() => FakeDesk.start(name: '客厅的 Mac')))!..runtimes = [runtime('r')];
      desk.sessions = [
        session(
          's',
          more: {
            'remote': {'peerId': other.host.peerId},
          },
        ),
      ];
      await tester.openChat([desk, other], find.text('排队发送，这一轮结束后自动发出'));
    });

    testWidgets('提问卡和离线的提示优先', (tester) async {
      final desk = await running(tester, [runtime('r')], asking: true);
      await tester.openChat([desk], find.text('直接发消息可跳过'));
      desk.cut();
      await tester.waitOffline();
      await tester.show(find.text('连上后才能发送，可以先写'));
    });
  });

  group('提问卡', () {
    testWidgets('窄屏大字号下输入框里的跳过提示完整显示', (tester) async {
      final desk = await start(tester);
      tester.view.physicalSize = const Size(360 * 3, 844 * 3);
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      desk.items['s'] = [batch('q')];
      final hint = find.text('直接发消息可跳过');
      await tester.openChat([desk], hint);
      final text = find.descendant(of: hint, matching: find.byType(RichText));
      expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse);
    });

    for (final (name, chat) in [('普通对话', session('s', title: '主对话')), ('Domo 主对话', domo('s', title: '主对话'))]) {
      testWidgets('$name里逐题答、跳过、断线后核对，答完能看到选了什么', (tester) async {
        final desk = await start(tester);
        desk
          ..coordinator = 'lead'
          ..sessions = [chat]
          ..items['s'] = [agent('a', '有两件事要你定'), batch('q')];
        final computers = await tester.openChat([desk], find.text('2 个问题等你回答'));
        await tester.tapOn(find.text('JSON'));
        expect(find.text('还有 1 题没答，可以跳过'), findsOneWidget);

        // 发送途中断线。
        final answered = desk.host.onMessage;
        Request? lost;
        desk.host.onMessage = (message, _) {
          if (message case final Request request when request.command is SendTurn) lost = request;
        };
        await tester.tapOn(find.text('发送 1 个回答'));
        await tester.waitFor(() => lost != null);
        expect((lost!.command as SendTurn).answers!.toJson(), {
          'itemId': 'q',
          'results': [
            {'option': 1},
            <String, Object?>{},
          ],
        });
        desk.host.onMessage = answered;
        final again = <Request>[];
        desk.answer = (request) {
          if (request.command is SendTurn) again.add(request);
          return null;
        };
        final restore = desk.cut();
        await tester.waitFor(() => computers.all.single.conversation('s').interrupted);
        expect(find.textContaining('连上后会自动核对'), findsNothing);
        desk.credited.clear();
        restore();
        await tester.waitFor(() => again.isNotEmpty && desk.credited.contains('s'));
        expect(again.single.requestId, lost!.requestId);

        desk.emit(
          updated(
            2,
            batch(
              'q',
              status: QuestionBatchItemStatus.answered,
              results: const [BatchResult(option: 1), BatchResult()],
            ),
          ),
        );
        await tester.show(find.text('回答了 1 题，跳过 1 题：JSON'));
      });
    }
  });

  group('分叉', () {
    Session forked({String? topicOf}) => session(
      's',
      title: '导出（分叉）',
      more: {
        'topicOf': ?topicOf,
        'forkedFrom': {
          'sessionId': 'source',
          'at': {'kind': 'item', 'id': 'x'},
          'throughSeq': 1,
          'method': 'native',
          'replayedTokens': 0,
        },
      },
    );
    Future<FakeDesk> fork(WidgetTester tester, {String? topicOf}) async {
      final desk = await start(tester);
      final chat = forked(topicOf: topicOf);
      return desk
        ..sessions = [chat]
        ..entities['s'] = [chat]
        ..items['s'] = [user('u', '换个思路')];
    }

    testWidgets('在开头标出从哪个对话分出，点开回到那里', (tester) async {
      final desk = await fork(tester);
      desk.sessions.add(session('source', title: '导出'));
      await tester.openChat([desk], find.text('从这里分叉'));
      expect(find.text('导出（分叉）'), findsOneWidget);
      expect(tester.getTopLeft(find.text('从这里分叉')).dy, lessThan(tester.getTopLeft(find.text('换个思路')).dy));
      expect(tester.cards(), isEmpty);
      await tester.tapOn(find.text('来自“导出”'));
      expect(find.text('导出'), findsOneWidget);
      expect(find.text('从这里分叉'), findsNothing);
    });

    testWidgets('原对话已归档时单独读取，读不到时不能点，不露出 ID', (tester) async {
      final desk = await fork(tester);
      desk.entities['source'] = [
        session('source', title: '导出', more: {'archived': true}),
      ];
      desk.answer = (request) => switch (request.command) {
        GetSnapshot(sessionId: 'source') when !desk.entities.containsKey('source') => Error(
          requestId: request.requestId,
          error: const CommandError(code: 'NotFound', message: 'Session not found'),
        ),
        _ => null,
      };
      await tester.openChat([desk], find.text('来自“导出”'));
      await tester.tapOn(find.text('来自“导出”'));
      expect(find.text('从这里分叉'), findsNothing);
      await tester.tapOn(find.byTooltip('返回'));

      desk.entities.remove('source');
      await tester.pumpWidget(const SizedBox());
      await tester.openChat([desk], find.text('从这里分叉'));
      expect(find.text('来自原来的对话'), findsOneWidget);
      expect(find.textContaining('source'), findsNothing);
      await tester.tapOn(find.text('来自原来的对话'));
      expect(find.text('从这里分叉'), findsOneWidget);
    });

    testWidgets('话题从主对话开出，不标', (tester) async {
      await tester.openChat([await fork(tester, topicOf: 'main')], find.text('换个思路'));
      expect(find.text('从这里分叉'), findsNothing);
    });

    testWidgets('要往前翻的对话，翻到头才出现', (tester) async {
      final desk = await fork(tester);
      desk.items['s'] = [for (var i = 0; i < 60; i++) user('u$i', '第 $i 条')];
      desk.answer = (request) => switch (request.command) {
        GetSnapshot(before: _?) => Response(
          requestId: request.requestId,
          result: snapshot(1, desk.items['s']!.sublist(0, 10)),
        ),
        _ => null,
      };
      await tester.openChat([desk], find.text('第 59 条'));
      expect(find.text('从这里分叉', skipOffstage: false), findsNothing);
      for (var i = 0; i < 12 && find.text('从这里分叉').evaluate().isEmpty; i++) {
        await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 600));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('从这里分叉'), findsOneWidget);
      expect(find.text('第 0 条'), findsOneWidget);
    });
  });

  group('消息来源', () {
    testWidgets('写明来自哪个对话、插件或委派的任务，不画成我的消息，点开来源', (tester) async {
      final desk = await start(tester);
      desk
        ..coordinator = 'lead'
        ..pluginName = {'zh': '任务面板', 'en': 'Task board'}
        ..sessions.add(session('other', title: '登录重构'))
        ..items['s'] = [
          user('u', '我说的'),
          _incoming('a', '改用第二个方案', {'kind': 'session', 'sessionId': 'other'}),
          _incoming('b', 'Check the ledger', {'kind': 'plugin', 'pluginId': 'lead'}),
          _delegation(),
          _incoming('c', '<tenon-event kind="approval">secret-id', {'kind': 'delegation', 'delegationId': 'd'}),
        ];
      await tester.openChat([desk], find.text('我说的'));
      expect(find.byType(Bubble), findsOneWidget);
      expect(find.text('来自插件 任务面板'), findsOneWidget);
      expect(find.text('“跑测试”请求批准'), findsOneWidget);
      // 写给 Agent 的原文不显示。
      expect(find.descendant(of: find.byType(ReplyCard), matching: find.byType(LongText)), findsNWidgets(2));
      expect(find.textContaining('secret-id', findRichText: true), findsNothing);

      await tester.tapOn(find.text('来自“登录重构”'));
      expect(find.byType(SessionPage), findsOneWidget);
      expect(find.text('登录重构'), findsOneWidget);
    });

    testWidgets('来源卡的复制按钮和发送时间在卡片外部下方靠左，隐藏正文的委派审批卡不显示复制', (tester) async {
      tester.usePhone();
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      final at = DateTime.now().copyWith(hour: 15, minute: 8, second: 0).millisecondsSinceEpoch;
      final desk = await start(tester);
      desk
        ..sessions.add(session('other', title: '登录重构'))
        ..items['s'] = [
          _delegation(),
          UserMessageItem.fromJson({
            ..._incoming('a', '改用第二个方案', {'kind': 'session', 'sessionId': 'other'}).toJson(),
            'startedAt': at,
          }),
          UserMessageItem.fromJson({
            ..._incoming('c', '<tenon-event kind="approval">secret-id', {
              'kind': 'delegation',
              'delegationId': 'd',
            }).toJson(),
            'startedAt': at + 60000,
          }),
          agent('r', '收到', status: ItemStatus.completed),
        ];
      await tester.openChat([desk], find.text('改用第二个方案'));

      // 来源卡 a 与 Agent 回复卡 r 各有一个复制按钮；委派审批卡 c 隐藏正文所以没有复制按钮。
      final copies = find.byTooltip('复制');
      expect(copies, findsNWidgets(2));
      expect(find.descendant(of: find.byType(ReplyCard), matching: copies), findsNothing);

      final sourceCard = find.ancestor(of: find.text('改用第二个方案'), matching: find.byType(ReplyCard)).first;
      final approvalCard = find.ancestor(of: find.text('“跑测试”请求批准'), matching: find.byType(ReplyCard)).first;
      final replyCard = find.ancestor(of: find.text('收到'), matching: find.byType(ReplyCard)).first;
      final sourceRect = tester.getRect(sourceCard);
      final approvalRect = tester.getRect(approvalCard);
      final replyRect = tester.getRect(replyCard);
      final sourceFooter = find.ancestor(of: sourceCard, matching: find.byType(MessageWithFooter)).first;
      final sourceCopy = find.descendant(of: sourceFooter, matching: find.byTooltip('复制'));
      expect(tester.getSize(sourceCopy), const Size.square(44));
      expect(tester.getTopLeft(sourceCopy).dx, closeTo(sourceRect.left, 0.1));
      expect(tester.getTopLeft(find.text('15:08')).dy, greaterThan(sourceRect.bottom));
      // 紧跟其后的卡片不再叠加额外留白（含复制按钮操作行高 33，仅时间行高 28）。
      expect(approvalRect.top - sourceRect.bottom, closeTo(33, 0.1));
      expect(replyRect.top - approvalRect.bottom, closeTo(28, 0.1));
      // 委派审批卡 c 仍显示卡外时间。
      expect(tester.getTopLeft(find.text('15:09')).dy, greaterThan(approvalRect.bottom));

      await tester.tap(sourceCopy);
      await tester.pump();
      expect(copied, ['改用第二个方案']);
    });

    testWidgets('话题的第一句由主对话写，不画成我的消息，点开主对话', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions.add(session('main', title: '登录重构'))
        ..items['s'] = [_replyFrom('a', '先定缓存放哪', 'main'), agent('b', '好'), user('c', '我说的', turnId: 'n')];
      await tester.openChat([desk], find.text('先定缓存放哪'));
      expect(find.descendant(of: find.byType(Bubble), matching: find.text('我说的')), findsOneWidget);
      expect(find.byType(Bubble), findsOneWidget);
      await tester.tapOn(find.text('来自“登录重构”'));
      expect(find.text('登录重构'), findsOneWidget);
    });

    testWidgets('委派的任务的第一句由派出它的 Agent 写，之后的是我说的', (tester) async {
      final desk = await start(tester);
      final chat = session(
        's',
        title: '改文案',
        more: {
          'delegatedFrom': {'sessionId': 'main', 'delegationId': 'd'},
        },
      );
      desk
        ..sessions = [chat, session('main', title: '管家')]
        ..entities['s'] = [chat]
        ..items['s'] = [user('a', '把文案改短'), agent('b', '好'), user('c', '按钮大一点', turnId: 'n')];
      await tester.openChat([desk], find.text('把文案改短'));
      expect(find.byType(Bubble), findsOneWidget);
      expect(find.descendant(of: find.byType(Bubble), matching: find.text('按钮大一点')), findsOneWidget);
      await tester.tapOn(find.text('把文案改短'));
      expect(find.text('改文案'), findsOneWidget);
      final source = find.ancestor(of: find.text('来自“管家”'), matching: find.byType(InkWell)).first;
      expect(tester.getSize(source).height, greaterThanOrEqualTo(44));
      expect(find.descendant(of: source, matching: findLine(LineIcons.caretRight)), findsOneWidget);
      await tester.tapOn(find.descendant(of: source, matching: findLine(LineIcons.chatText)));
      expect(find.text('管家'), findsOneWidget);
    });

    group('其他电脑派来的', () {
      /// 书房的 Mac 上的 `s` 由客厅的 Mac 上的 `boss` 派出，后来又补了一句。
      Future<(FakeDesk, FakeDesk)> dispatched(WidgetTester tester, {String? peerId}) async {
        final desk = await start(tester);
        final other = (await tester.runAsync(() => FakeDesk.start(name: '客厅的 Mac')))!;
        final chat = session(
          's',
          title: '改文案',
          more: {
            'delegatedFrom': {'sessionId': 'boss', 'delegationId': 'd', 'peerId': peerId ?? other.host.peerId},
          },
        );
        desk
          ..sessions = [chat]
          ..entities['s'] = [chat]
          ..items['s'] = [
            user('a', '把文案改短'),
            _incoming('b', '标题也改', {'kind': 'session', 'sessionId': 'boss', 'remote': true}),
          ];
        return (desk, other);
      }

      testWidgets('写明电脑和对话，长标题截断，点开那台上的对话', (tester) async {
        final (desk, other) = await dispatched(tester);
        final title = '安排发布' * 20;
        other.sessions = [session('boss', title: title)];
        await tester.openChat([desk, other], find.text('把文案改短'));
        final source = find.text('来自 客厅的 Mac 上的“$title”');
        expect(source, findsNWidgets(2));
        final text = find.descendant(of: source.first, matching: find.byType(RichText));
        expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isTrue);
        expect(tester.takeException(), isNull);
        await tester.tap(source.first);
        await tester.show(find.text(title));
      });

      testWidgets('那台上没有这个对话时只写电脑，同一 ID 在别的电脑上也不认', (tester) async {
        final (desk, other) = await dispatched(tester);
        desk.sessions.add(session('boss', title: '别的对话'));
        await tester.openChat([desk, other], find.text('把文案改短'));
        expect(find.text('来自 客厅的 Mac 上的对话'), findsNWidgets(2));
        expect(find.textContaining('别的对话'), findsNothing);
      });

      testWidgets('手机没和那台配对时只写类别', (tester) async {
        final (desk, other) = await dispatched(tester, peerId: 'unpaired');
        other.sessions = [session('boss', title: '别的对话')];
        await tester.openChat([desk, other], find.text('把文案改短'));
        expect(find.text('来自其他电脑上的对话'), findsNWidgets(2));
      });
    });

    testWidgets('查不到名字时只写类别，不露出 ID', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        _replyFrom('e', '戊', 'secret-5'),
        _incoming('a', '甲', {'kind': 'session', 'sessionId': 'secret-1'}),
        _incoming('b', '乙', {'kind': 'session', 'sessionId': 'secret-2', 'remote': true}),
        _incoming('c', '丙', {'kind': 'plugin', 'pluginId': 'secret-3'}),
        _incoming('d', '丁', {'kind': 'delegation', 'delegationId': 'secret-4'}),
      ];
      await tester.openChat([desk], find.text('甲'));
      expect(find.text('来自其他对话'), findsNWidgets(2));
      expect(find.ancestor(of: find.text('来自其他对话'), matching: find.byType(InkWell)), findsNothing);
      for (final text in ['来自其他电脑上的对话', '来自插件', '委派的任务请求批准']) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.textContaining('secret'), findsNothing);
    });
  });

  group('话题交回', () {
    testWidgets('显示结论、遗留问题和主对话是否已收到，点开头打开话题', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions.add(session('topic', title: '缓存放哪'))
        ..items['s'] = [
          _result('放在 **内存** 里', issues: ['重启后会丢', '多台电脑不共享']),
        ];
      await tester.openChat([desk], find.text('缓存放哪'));
      expect(_notes('话题交回的结论 · 主对话尚未确认收到'), findsOneWidget);
      expect(find.text('放在 内存 里', findRichText: true), findsOneWidget);
      expect(find.text('遗留问题 2'), findsOneWidget);
      expect(find.text('重启后会丢'), findsOneWidget);

      await tester.waitFor(() => desk.credited.contains('s'));
      desk.emit(updated(2, _result('放在内存里', delivered: true)));
      await tester.show(_notes('话题交回的结论 · 主对话已收到'));
      expect(find.textContaining('遗留问题'), findsNothing);

      desk.items['topic'] = [_result('放在内存里')];
      await tester.tapOn(find.text('缓存放哪'));
      // 话题里写的是已经交出去，点它回到主对话。
      await tester.tapOn(find.text('已交给主对话'));
      expect(find.byType(SessionPage), findsOneWidget);
      expect(find.text('主对话'), findsOneWidget);
    });

    testWidgets('被新的一次取代后只留开头，可以展开', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        _result('先放内存', id: 'r1', delivered: true),
        _result('改放磁盘', id: 'r2', revision: 2, delivered: true),
      ];
      await tester.openChat([desk], find.text('改放磁盘'));
      expect(_notes('第 1 次交回 · 已有更新'), findsOneWidget);
      expect(_notes('第 2 次交回 · 主对话已收到'), findsOneWidget);
      expect(find.text('先放内存'), findsNothing);
      await tester.tapOn(find.text('展开这次的结论'));
      expect(find.text('先放内存'), findsOneWidget);
    });

    testWidgets('长的结论先收起一部分', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        _result([for (var i = 0; i < 30; i++) '第 $i 点'].join('\n\n')),
      ];
      await tester.openChat([desk], find.text('第 0 点'));
      final short = tester.getSize(find.byType(LongText)).height;
      await tester.tapOn(find.text('展开全部'));
      expect(tester.getSize(find.byType(LongText)).height, greaterThan(short * 2));
      expect(find.text('收起', skipOffstage: false), findsOneWidget);
    });
  });

  group('话题提议', () {
    Future<FakeDesk> propose(WidgetTester tester, {String? started, String? first}) async {
      final desk = await start(tester, height: 1200);
      return desk
        ..runtimes = [
          runtime('r', harness: 'codex'),
          runtime('claude'),
          runtime('pi', modes: ['full-access'], defaultMode: 'full-access'),
        ]
        ..items['s'] = [_proposal(started: started, first: first)];
    }

    List<OpenTopic> opened(FakeDesk desk) => desk.commands.whereType<OpenTopic>().toList();

    testWidgets('选好 Agent 和模型再开始，权限高于主对话的不能选', (tester) async {
      final desk = await propose(tester);
      await tester.openChat([desk], find.text('缓存'));
      expect(find.text('要定：放内存还是磁盘'), findsOneWidget);
      await tester.waitFor(() => find.text('Codex').evaluate().length == 2);

      await tester.tapOn(find.text('Codex').first);
      expect(find.text('权限高于主对话，不能选'), findsOneWidget);
      await tester.tapOn(find.text('Claude'));
      await tester.tapOn(find.textContaining('SMALL').first);
      await tester.tapOn(find.text('BIG'));
      // 选完不收起，点上面空白处关掉。
      await tester.tapAt(const Offset(10, 60));
      await tester.pumpAndSettle();
      await tester.tapOn(find.text('开始').first);
      await tester.waitFor(() => opened(desk).isNotEmpty);
      expect(opened(desk).single.toJson(), {
        'type': 'OpenTopic',
        'sessionId': 's',
        'proposal': {'itemId': 'p', 'topicId': '1'},
        'runtimeId': 'claude',
        'config': {'modelId': 'big', 'permissionMode': 'auto'},
      });

      await tester.tapOn(find.text('全部开始'));
      await tester.waitFor(() => opened(desk).length == 2);
      expect(opened(desk).last.toJson(), {
        'type': 'OpenTopic',
        'sessionId': 's',
        'proposal': {'itemId': 'p', 'topicId': '2'},
      });
    });

    testWidgets('选模型时在电脑上勾选了常用的，列表跟着变', (tester) async {
      final desk = await propose(tester);
      final computers = await tester.openChat([desk], find.text('缓存'));
      await tester.waitFor(() => find.text('Codex').evaluate().length == 2);
      await tester.tapOn(find.text('Codex').first);
      await tester.tapOn(find.text('Claude'));
      await tester.waitFor(() => computers.all.single.newTask.runtimes != null);
      await tester.tapOn(find.textContaining('SMALL').first);
      expect(find.textContaining('其他模型'), findsNothing);
      final favored = {
        ...desk.runtimes.firstWhere((item) => item.id == 'claude').toJson(),
        'favoriteModelIds': ['small'],
      };
      desk.send(RuntimeUpdated(runtime: Runtime.fromJson(favored)));
      await tester.show(find.textContaining('其他模型'));
    });

    testWidgets('没能开始时写明原因，可以再试', (tester) async {
      final desk = await propose(tester);
      desk.answer = (request) => request.command is OpenTopic
          ? Error(
              requestId: request.requestId,
              error: const CommandError(code: 'Oops', message: '目录不见了'),
            )
          : null;
      await tester.openChat([desk], find.text('缓存'));
      await tester.tapOn(find.text('开始').first);
      await tester.show(find.textContaining('没能开始：'));
      await tester.tapOn(find.text('开始').first);
      await tester.waitFor(() => opened(desk).length == 2);
    });

    testWidgets('第一句没确认送达时只写明，没发出去的可以重发，又失败还能再发', (tester) async {
      final desk = await propose(tester, started: 'topic', first: 'unconfirmed');
      desk.sessions.add(session('topic', title: '缓存放哪'));
      await tester.openChat([desk], find.text('话题已建好，但不确定第一句有没有送到，请打开话题看看'));
      expect(find.textContaining('已开始'), findsNothing);
      expect(find.text('重发'), findsNothing);

      await tester.waitFor(() => desk.credited.contains('s'));
      desk.emit(updated(2, _proposal(started: 'topic', first: 'failed')));
      await tester.show(find.text('话题已建好，第一句没发出去'));
      for (var times = 1; times <= 2; times++) {
        await tester.tapOn(find.text('重发'));
        await tester.waitFor(() => opened(desk).length == times);
        // 又没发出去，条目没有变化。
        await tester.show(find.text('重发'));
      }
      expect(opened(desk).last.toJson(), {
        'type': 'OpenTopic',
        'sessionId': 's',
        'proposal': {'itemId': 'p', 'topicId': '1', 'retryFirstMessage': true},
      });

      desk.emit(updated(3, _proposal(started: 'topic')));
      await tester.show(_notes('已开始 · 要定：放内存还是磁盘'));
      expect(find.textContaining('第一句'), findsNothing);
      await tester.tapOn(find.text('缓存'));
      expect(find.text('缓存放哪'), findsOneWidget);
    });

    testWidgets('已开始的点开对应的对话，旧版电脑只列出提议', (tester) async {
      final desk = await propose(tester, started: 'topic');
      desk
        ..topics = false
        ..sessions.add(session('topic', title: '缓存放哪'));
      await tester.openChat([desk], _notes('已开始 · 要定：放内存还是磁盘'));
      expect(find.text('开始'), findsNothing);
      expect(find.text('全部开始'), findsNothing);
      await tester.tapOn(find.text('缓存'));
      expect(find.text('缓存放哪'), findsOneWidget);
    });
  });

  group('自有工具', () {
    const uuid = 'b28bb829-93f8-4c5c-8a21-528acd145524';
    ToolItem call(String name, Map<String, Object?> input, String output) => ToolItem(
      id: name,
      turnId: 't',
      title: 'mcp__tenon__$name',
      kind: ToolKind.other,
      status: ItemStatus.completed,
      rawInput: input,
      locations: const [],
      content: [MarkdownContent(text: output)],
    );

    testWidgets('基础中继下按同一对话的委派查找，点标题直接进入子对话', (tester) async {
      final desk = await start(tester);
      desk
        ..relayTier = RelayTier.ordinary
        ..sessions.add(session(uuid, title: '核对发布'))
        ..items['s'] = [
          _delegation(more: {'childSessionId': uuid}),
          call('read_session', {'delegationId': 'd', 'query': '进度'}, '{"items":[{"text":"私有原文"}]}'),
        ];
      final title = find.text('查看对话内容 核对发布 · “进度”');
      await tester.openChat([desk], title);
      expect(tester.getSize(find.byType(FoldRow)).height, greaterThanOrEqualTo(44));
      await tester.tapOn(title);
      expect(find.text('核对发布'), findsOneWidget);
      expect(find.textContaining('私有原文'), findsNothing);
    });

    for (final (name, label, output) in [
      ('list_sessions', '查看对话列表', '{"sessions":[{"id":"$uuid","background":true}]}'),
      ('get_delegation_tree', '查看委派的任务', '{"delegations":[{"id":"d","state":"running","childSessionId":"$uuid"}]}'),
    ]) {
      testWidgets('$label 里找到的对话整行可点', (tester) async {
        final desk = await start(tester);
        desk
          ..sessions.add(session(uuid, title: '核对发布'))
          ..items['s'] = [call(name, {}, output)];
        final title = find.text('$label 1 条');
        await tester.openChat([desk], title);
        await tester.tapOn(title);
        expect(find.textContaining(uuid, findRichText: true), findsNothing);
        final row = find.textContaining('核对发布');
        expect(
          tester.getSize(find.ancestor(of: row, matching: find.byType(InkWell)).first).height,
          greaterThanOrEqualTo(44),
        );
        await tester.tapOn(row);
        expect(find.text('核对发布'), findsOneWidget);
      });
    }

    testWidgets('基础中继下只显示消息正文，不显示输入和回执', (tester) async {
      final desk = await start(tester);
      desk
        ..relayTier = RelayTier.ordinary
        ..sessions.add(session(uuid, title: '核对发布'))
        ..items['s'] = [
          call('send_message', {'sessionId': uuid, 'text': '进度如何'}, '{"type":"Turn","sessionId":"$uuid"}'),
        ];
      final title = find.text('给对话发消息 核对发布');
      await tester.openChat([desk], title);
      await tester.tapOn(title);
      expect(find.text('进度如何'), findsOneWidget);
      expect(find.textContaining(uuid, findRichText: true), findsNothing);
    });

    testWidgets('同轮已经有话题结论卡时提交只留标题', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        call('submit_topic', {'conclusion': '选甲'}, '{"type":"Ok"}'),
        TopicResultItem.fromJson({
          ..._result('选甲').toJson(),
          'turnId': 't',
          'topicSessionId': 's',
          'mainSessionId': 'main',
        }),
      ];
      await tester.openChat([desk], find.text('交回结论'));
      expect(tester.widget<FoldRow>(find.byType(FoldRow)).id, isNull);
      expect(find.text('选甲', findRichText: true), findsOneWidget);
    });
  });

  group('委派的任务', () {
    testWidgets('只取消点到的委派，连点和电脑受理后不重复发，等跨机确认时写明状态', (tester) async {
      final desk = await start(tester)
        ..collaboration = true;
      desk.items['s'] = [
        _delegation(),
        _delegation(state: 'reported', more: {'id': 'other'}, item: {'id': 'second', 'task': '另一件事'}),
      ];
      await tester.openChat([desk], find.text('另一件事'));
      await tester.tapOn(find.byTooltip('展开').last);
      final cancel = find.text('取消委派');
      await tester.tap(cancel);
      await tester.tap(cancel);
      await tester.waitFor(() => desk.commands.whereType<CancelDelegation>().isNotEmpty);
      final sent = desk.commands.whereType<CancelDelegation>().single;
      expect((sent.sessionId, sent.delegationId), ('s', 'other'));
      expect(cancel, findsNothing);
      expect(find.text('正在取消…'), findsWidgets);
      desk.emit(
        updated(
          2,
          _delegation(
            state: 'unknown',
            more: {'id': 'other', 'cancelPending': true},
            item: {'id': 'second', 'task': '另一件事'},
          ),
        ),
      );
      await tester.show(find.text('已请求取消，等那台电脑确认'));
      expect(cancel, findsNothing);
      expect(desk.commands.whereType<CancelDelegation>(), hasLength(1));
    });

    testWidgets('取消委派失败只在原任务说明，可以重试', (tester) async {
      final desk = await start(tester)
        ..collaboration = true;
      desk.items['s'] = [_delegation()];
      desk.answer = (request) => request.command is CancelDelegation
          ? Error(
              requestId: request.requestId,
              error: const CommandError(code: 'CancelFailed', message: '任务还在运行'),
            )
          : null;
      await tester.openChat([desk], find.text('跑测试'));
      await tester.tapOn(find.byTooltip('展开'));
      await tester.tapOn(find.text('取消委派'));
      final failure = find.text('取消委派失败 · 任务还在运行');
      await tester.show(failure);
      desk.answer = null;
      await tester.tapOn(find.text('取消委派'));
      await tester.waitFor(() => desk.commands.whereType<CancelDelegation>().length == 2);
      expect(failure, findsNothing);
      desk.emit(updated(2, _delegation(state: 'cancelled')));
      await tester.show(find.text('已取消'));
      expect(find.text('取消委派'), findsNothing);
    });

    testWidgets('没协商会话协作时委派详情不显示取消', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        _delegation(more: {'permissionMode': 'auto'}),
      ];
      await tester.openChat([desk], find.text('跑测试'));
      await tester.tapOn(find.byTooltip('展开'));
      expect(find.textContaining('权限 · 自动'), findsOneWidget);
      expect(find.text('取消委派'), findsNothing);
    });

    test('同一对话有卡片才隐藏对应的委派步骤，失败、其他工具和未匹配的调用保留', () {
      ToolItem call(String id, String title, {String? key = 'd', ItemStatus status = ItemStatus.completed}) =>
          ToolItem.fromJson({
            ...command(id, title, status: status).toJson(),
            'rawInput': {'delegationId': ?key},
          });
      final timeline = Timeline(
        snapshot(0, [
          command('a', 'ls'),
          call('run', 'tenon / delegate', status: ItemStatus.running),
          call('retry', 'tenon__delegate'),
          call('late', 'mcp__tenon__delegate', key: null),
          call('fail', 'tenon / delegate', status: ItemStatus.failed),
          call('other', 'mcp__other__delegate'),
          call('cancel', 'tenon__cancel'),
          call('missing', 'mcp__tenon__delegate', key: 'other'),
        ]),
      );
      Iterable<String> steps() => timeline.rows.first.entries.map((entry) => entry.value.id);
      expect(steps(), hasLength(8));
      timeline.apply(added(1, _delegation(item: {'turnId': 'next'})));
      expect(steps(), ['a', 'late', 'fail', 'other', 'cancel', 'missing']);
      expect(timeline.apply(updated(2, call('late', 'mcp__tenon__delegate'))), isTrue);
      expect(timeline.apply(updated(3, call('run', 'tenon / delegate', status: ItemStatus.failed))), isTrue);
      expect(steps(), ['a', 'run', 'fail', 'other', 'cancel', 'missing']);
    });

    testWidgets('同轮相邻的委派仅隔一条细线，正文、过程行和换轮都分开，每条独立展开', (tester) async {
      final desk = await start(tester);
      DelegationItem card(String id, {String turn = 't'}) =>
          _delegation(more: {'id': id, 'permissionMode': 'auto'}, item: {'id': id, 'task': id, 'turnId': turn});
      desk.items['s'] = [
        card('甲'),
        card('乙'),
        agent('a', '说明'),
        card('丙'),
        command('c', 'ls'),
        card('丁'),
        card('戊', turn: 'next'),
      ];
      await tester.openChat([desk], find.text('乙'));
      Finder row(String title) => find.ancestor(of: find.text(title), matching: find.byType(DelegationBrief));
      double gap(String a, String b) => tester.getTopLeft(row(b)).dy - tester.getBottomLeft(row(a)).dy;
      expect(gap('甲', '乙'), 1);
      expect(gap('乙', '丙'), greaterThan(1));
      expect(gap('丙', '丁'), greaterThan(1));
      expect(gap('丁', '戊'), greaterThan(1));
      await tester.tapOn(find.descendant(of: row('乙'), matching: find.byTooltip('展开')));
      expect(find.descendant(of: row('乙'), matching: find.textContaining('权限 · 自动')), findsOneWidget);
      expect(find.byTooltip('收起'), findsOneWidget);
      expect(gap('甲', '乙'), 1);
    });

    testWidgets('取消且没回复只占一行，点展开才看到未提交结论和权限', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        _delegation(
          state: 'cancelled',
          more: {'permissionMode': 'full-access'},
          item: {
            'status': 'cancelled',
            'startedAt': 1000,
            'endedAt': 4000,
            'receipt': {
              'turnId': 'x',
              'revision': 1,
              'status': 'cancelled',
              'text': '',
              'summary': {'submitted': false, 'text': ''},
            },
          },
        ),
      ];
      await tester.openChat([desk], find.text('已取消'));
      expect(tester.getSize(find.byType(DelegationBrief)).height, 44);
      expect(tester.getSize(find.byTooltip('展开')), const Size(44, 44));
      expect(find.text('3 秒'), findsOneWidget);
      expect(find.textContaining('无回复'), findsNothing);
      expect(find.textContaining('没有提交结论'), findsNothing);
      expect(find.textContaining('完全访问'), findsNothing);
      await tester.tapOn(find.byTooltip('展开'));
      expect(find.textContaining('Agent 没有提交结论'), findsOneWidget);
      expect(find.textContaining('权限 · 完全访问'), findsOneWidget);
      await tester.tapOn(find.byTooltip('收起'));
      expect(tester.getSize(find.byType(DelegationBrief)).height, 44);
    });

    testWidgets('失败原因和交接去向不用展开就能看到', (tester) async {
      final desk = await start(tester);
      desk.sessions.add(session('next', title: '接手测试'));
      desk.items['s'] = [
        _delegation(state: 'failed', item: {'takenOverBy': 'next', 'reason': '编译失败'}),
      ];
      await tester.openChat([desk], find.text('编译失败'));
      expect(find.text('已由“接手测试”接手'), findsOneWidget);
    });

    testWidgets('部分完成和遇阻用结论状态，不写已完成', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        for (final (state, outcome) in [('reported', 'partial'), ('completed', 'blocked')])
          _delegation(
            state: state,
            more: {'id': outcome},
            item: {
              'id': outcome,
              'receipt': {
                'turnId': 'x',
                'revision': 1,
                'status': 'completed',
                'text': '完整回复',
                'summary': {'submitted': true, 'text': '测试记录', 'outcome': outcome},
              },
            },
          ),
      ];
      await tester.openChat([desk], find.text('只做完一部分'));
      expect(find.text('遇到阻碍，没法继续'), findsOneWidget);
      expect(find.text('已完成'), findsNothing);
    });

    testWidgets('标明状态、Agent、电脑和独立工作区，点开那台电脑上的对话', (tester) async {
      final desk = await start(tester);
      final other = await start(tester, name: '机房的 Mac');
      desk.items['s'] = [
        _delegation(
          more: {
            'targetPeerId': other.host.peerId,
            'childSessionId': 'child',
            'workspace': {'path': '/w', 'repositories': <String>[], 'notice': ''},
          },
        ),
      ];
      other
        ..runtimes = [runtime('r', harness: 'codex')]
        ..sessions = [session('child', title: '跑测试的对话')];
      await tester.openChat([desk, other], find.text('跑测试'));
      await tester.show(find.text('Codex · 机房的 Mac'));
      expect(find.text('进行中'), findsOneWidget);
      expect(find.textContaining('独立工作区'), findsNothing);
      await tester.tapOn(find.byTooltip('展开'));
      expect(find.textContaining('独立工作区 · /w'), findsOneWidget);
      await tester.tapOn(find.descendant(of: find.byType(DelegationBrief), matching: find.text('跑测试')));
      expect(find.text('跑测试的对话'), findsOneWidget);
    });

    testWidgets('短断线不提示委派的目标电脑离线', (tester) async {
      final desk = await start(tester);
      final other = await start(tester, name: '机房的 Mac');
      desk.items['s'] = [
        _delegation(more: {'targetPeerId': other.host.peerId, 'childSessionId': 'child'}),
      ];
      other.sessions = [session('child')];
      final computers = await tester.openChat([desk, other], find.text('跑测试'));
      other.cut();
      await tester.waitFor(() => computers.all.last.buffering);
      expect(find.text('暂时连不上那台电脑'), findsNothing);
      await tester.waitOffline();
      expect(find.text('暂时连不上那台电脑'), findsOneWidget);
    });

    testWidgets('委派给搭档时只写搭档名，本机省略电脑名', (tester) async {
      final desk = await start(tester);
      desk
        ..runtimes = [runtime('r', harness: 'codex')]
        ..items['s'] = [
          _delegation(
            more: {
              'partner': {'id': 'p', 'name': '代码审查'},
            },
          ),
        ];
      await tester.openChat([desk], find.text('代码审查'));
      expect(find.descendant(of: find.byType(DelegationBrief), matching: find.textContaining('书房的 Mac')), findsNothing);
      tester.platformDispatcher.localesTestValue = const [Locale('en')];
      await tester.pumpAndSettle();
      expect(find.text('代码审查'), findsOneWidget);
      expect(find.text('In progress'), findsOneWidget);
    });

    testWidgets('没和手机配对的电脑写明打不开，不露出设备 ID', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        _delegation(
          more: {'targetPeerId': 'unknown', 'childSessionId': 'child'},
          item: {
            'pending': [
              {
                'deviceId': 'x',
                'sessionId': 'c',
                'itemId': 'i',
                'turnId': 't',
                'kind': 'approval',
                'status': 'pending',
              },
            ],
          },
        ),
      ];
      await tester.openChat([desk], find.text('跑测试'));
      expect(find.text('Agent · 另一台电脑'), findsOneWidget);
      expect(find.text('这台设备没有和那台电脑配对，在这里打不开这个对话'), findsOneWidget);
      expect(find.text('1 件事等你处理，请到那台电脑上的子对话处理'), findsOneWidget);
      expect(find.textContaining('点开对话'), findsNothing);
    });

    testWidgets('英文里打不开的任务也写明有几件事等处理', (tester) async {
      final desk = await start(tester);
      tester.platformDispatcher.localesTestValue = const [Locale('en')];
      for (final count in [1, 2]) {
        desk.items['s'] = [
          _delegation(
            more: {'targetPeerId': 'unknown', 'childSessionId': 'child'},
            item: {
              'pending': [
                for (var i = 0; i < count; i++)
                  {
                    'deviceId': 'x',
                    'sessionId': 'c',
                    'itemId': 'i$i',
                    'turnId': 't',
                    'kind': 'approval',
                    'status': 'pending',
                  },
              ],
            },
          ),
        ];
        await tester.openChat([desk], find.text('跑测试'));
        expect(find.textContaining(count == 1 ? '1 thing needs you' : '2 things need you'), findsOneWidget);
      }
    });

    for (final state in ['reported', 'running', 'awaiting_input']) {
      testWidgets('委派 $state 时，决定提示与内容只在本轮结束后显示', (tester) async {
        final desk = await start(tester);
        desk.items['s'] = [
          _delegation(
            state: state,
            item: {
              'receipt': {
                'turnId': 'x',
                'revision': 1,
                'status': 'completed',
                'text': '完整回复',
                'summary': {'submitted': true, 'outcome': 'blocked', 'text': '等待选择', 'decision': '是否切换方案'},
              },
            },
          ),
        ];
        await tester.openChat([desk], find.text('跑测试'));
        final visible = state == 'reported' ? findsOneWidget : findsNothing;
        expect(find.text('需要你决定'), visible);
        expect(find.text('是否切换方案'), visible);
        if (state != 'reported') {
          final status = find.text(state == 'running' ? '进行中' : '等待输入');
          expect(find.descendant(of: find.byType(DelegationBrief), matching: status), findsOneWidget);
        }
      });
    }

    testWidgets('显示交回的结论、遗留问题和要用户决定的事，可以看完整回复', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        _delegation(
          state: 'completed',
          item: {
            'receipt': {
              'turnId': 'x',
              'revision': 1,
              'status': 'completed',
              'text': '完整的回复',
              'summary': {
                'submitted': true,
                'outcome': 'partial',
                'text': '改好了两处',
                'openIssues': ['还差文档'],
                'decision': '要不要升级依赖',
              },
            },
          },
        ),
      ];
      await tester.openChat([desk], find.text('改好了两处'));
      expect(find.text('已完成'), findsNothing);
      expect(find.text('只做完一部分'), findsNothing);
      expect(find.text('还差文档'), findsNothing);
      expect(find.text('完整的回复'), findsNothing);
      for (final text in ['遗留问题 1', '需要你决定', '要不要升级依赖']) {
        expect(find.text(text), findsOneWidget);
      }
      await tester.tapOn(find.text('展开'));
      expect(find.text('完整的回复'), findsOneWidget);
      expect(find.text('改好了两处'), findsNothing);
      expect(find.text('还差文档'), findsOneWidget);
      await tester.tapOn(find.text('收起'));
      expect(find.text('改好了两处'), findsOneWidget);
      expect(find.text('还差文档'), findsNothing);
    });

    testWidgets('断线后写明是上次同步的状态，没有授权的写明已拒绝', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        _delegation(),
        _delegation(
          state: 'cancelled',
          more: {
            'permissionRequest': {
              'harness': 'pi',
              'parentMode': 'auto',
              'requestedMode': 'full-access',
              'decision': 'deny',
            },
          },
          item: {'id': 'denied'},
        ),
      ];
      await tester.openChat([desk], find.text('已取消'));
      expect(find.textContaining('创建授权'), findsNothing);
      final denied = find.ancestor(of: find.text('已取消'), matching: find.byType(DelegationBrief));
      await tester.tapOn(find.descendant(of: denied, matching: find.byTooltip('展开')));
      expect(find.textContaining('创建授权：拒绝'), findsOneWidget);
      desk.cut();
      await tester.waitOffline();
      await tester.show(find.text('上次同步的状态'));
    });
  });

  group('回复里的对话链接', () {
    testWidgets('显示标题和状态，ID 编码过也认得，点击打开', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions.addAll([session('child:1', title: '子对话'), session('topic', title: '缓存放哪')])
        ..activities = [activity('topic', status: ExecutionStatus.completed)]
        ..items['s'] = [
          _delegation(more: {'id': 'd:1', 'childSessionId': 'child:1'}),
          agent('a', '看 [测试](tenon://delegation/d:1) 和 [又一次](tenon://delegation/d%3A1)'),
          agent('b', '| 对话 | 说明 |\n| --- | --- |\n| [话题](tenon://session/topic) | 定缓存 |'),
          agent('c', '[没开始](tenon://session/child%3A1)'),
        ];
      await tester.openChat([desk], find.text('话题'));
      expect(find.text('运行中'), findsNWidgets(2));
      expect(find.text('完成'), findsOneWidget);
      expect(find.text('没开始'), findsOneWidget);

      await tester.waitFor(() => desk.credited.contains('s'));
      desk.emit(updated(2, _delegation(state: 'awaiting_input', more: {'id': 'd:1', 'childSessionId': 'child:1'})));
      await tester.waitFor(() => find.text('等你').evaluate().length == 2);
      desk.push(activity('topic', status: ExecutionStatus.running));
      await tester.show(find.text('运行中'));

      await tester.tapOn(find.text('又一次'));
      expect(find.text('子对话'), findsOneWidget);
      await tester.tap(find.byTooltip('返回'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tapOn(find.text('话题'));
      expect(find.text('缓存放哪'), findsOneWidget);
    });

    testWidgets('中文 ID 编码过或没编码都认得，编码坏了不出错', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        _delegation(more: {'id': '核对1'}),
        agent('a', '[甲](tenon://delegation/%E6%A0%B8%E5%AF%B91)、[乙](tenon://delegation/核对1)'),
        agent('b', '[丙](tenon://delegation/%E6%A0)'),
      ];
      await tester.openChat([desk], find.text('甲'));
      expect(find.text('运行中'), findsNWidgets(2));
      expect(find.textContaining('丙', findRichText: true), findsOneWidget);
    });

    testWidgets('其他对话写的原文里，委派的任务的链接只显示文字，对话的链接照常', (tester) async {
      final desk = await start(tester);
      const foreign = '[下一层](tenon://delegation/d)和[另一个](tenon://session/other)';
      desk
        ..sessions.addAll([session('child', title: '子对话'), session('other', title: '其他')])
        ..items['s'] = [
          _delegation(
            more: {'childSessionId': 'child'},
            item: {
              'receipt': {
                'turnId': 'x',
                'revision': 1,
                'status': 'completed',
                'text': '全文$foreign',
                'summary': {'submitted': true, 'outcome': 'done', 'text': foreign},
              },
            },
          ),
          _result(foreign),
          _incoming('m', foreign, {'kind': 'session', 'sessionId': 'other'}),
          agent('a', '[自己派的](tenon://delegation/d)'),
        ];
      await tester.openChat([desk], find.text('自己派的'));
      expect(find.text('另一个'), findsNWidgets(3));
      expect(find.textContaining('下一层', findRichText: true), findsNWidgets(3));
      // 只有自己写的那一个是标签。
      expect(find.text('下一层'), findsNothing);
      expect(find.text('运行中'), findsOneWidget);
      await tester.tapOn(find.text('展开'));
      expect(find.textContaining('全文下一层', findRichText: true), findsOneWidget);
      expect(find.text('运行中'), findsOneWidget);
      await tester.tapOn(find.text('另一个').first);
      expect(find.text('其他'), findsOneWidget);
    });

    testWidgets('点在标签上下一点也能打开，挨着两个时开近的', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions.addAll([session('a', title: '第一个'), session('b', title: '第二个')])
        ..items['s'] = [agent('m', '[甲](tenon://session/a)\\\n[乙](tenon://session/b)')];
      await tester.openChat([desk], find.text('甲'));
      await tester.pump();
      Future<void> open(String tag, double dy, String title) async {
        await tester.tapAt(tester.getCenter(find.text(tag)) + Offset(0, dy));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(title), findsOneWidget);
        await tester.tapOn(find.byTooltip('返回'));
      }

      await open('甲', -18, '第一个');
      await open('甲', 14, '第一个');
      await open('乙', 18, '第二个');
      await tester.tapAt(tester.getCenter(find.text('甲')) + const Offset(120, 0));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('主对话'), findsOneWidget);
    });

    testWidgets('断线时等用户处理的也写未同步', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions.add(session('ask'))
        ..activities = [activity('ask', waiting: 1)]
        ..items['s'] = [
          _delegation(state: 'awaiting_input'),
          agent('a', '[任务](tenon://delegation/d)、[对话](tenon://session/ask)'),
        ];
      await tester.openChat([desk], find.text('任务'));
      expect(find.text('等你'), findsNWidgets(2));
      desk.cut();
      await tester.waitOffline();
      await tester.waitFor(() => find.text('未同步').evaluate().length == 2);
      expect(find.text('等你'), findsNothing);
    });

    testWidgets('找不到时只显示文字，断线时在跑的写未同步', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions.add(session('run'))
        ..activities = [activity('run', status: ExecutionStatus.running)]
        ..items['s'] = [
          _delegation(),
          agent('a', '[测试](tenon://delegation/d)、[对话](tenon://session/run)'),
          agent('b', '[没有的任务](tenon://delegation/secret-1)和[没有的对话](tenon://session/secret-2)'),
        ];
      await tester.openChat([desk], find.text('测试'));
      expect(find.text('运行中'), findsNWidgets(2));
      for (final text in ['没有的任务', '没有的对话']) {
        expect(find.text(text), findsOneWidget);
        expect(
          find.ancestor(of: find.text(text), matching: find.byType(GestureDetector)).evaluate().length,
          lessThan(find.ancestor(of: find.text('测试'), matching: find.byType(GestureDetector)).evaluate().length),
        );
      }
      expect(find.textContaining('secret'), findsNothing);
      desk.cut();
      await tester.waitOffline();
      await tester.waitFor(() => find.text('未同步').evaluate().length == 2);
      expect(find.text('运行中'), findsNothing);
    });
  });

  group('已读', () {
    var seq = 1;
    setUp(() => seq = 1);

    /// 和电脑一样先推一轮结束的摘要，再补消息流。返回内容到了以后算不算看过。
    Future<bool> finish(WidgetTester tester, FakeDesk desk, Computer computer, int at) async {
      desk.push(activity('s', status: ExecutionStatus.completed, updatedAt: at));
      await tester.waitFor(() => computer.activityOf('s')?.updatedAt == at);
      await tester.pump();
      expect(computer.unseen('s'), isTrue, reason: '内容还没到');
      desk.emit(ended(++seq, 't$at', at: at));
      await tester.waitFor(() => computer.conversation('s').timeline!.lastEnd?.turnId == 't$at');
      await tester.pump();
      return !computer.unseen('s');
    }

    testWidgets('摘要先到、内容后到时，这一轮的内容都显示了才算', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [agent('a', '上一轮')];
      final computer = (await tester.openChat([desk], find.text('上一轮'))).all.first;
      await tester.waitFor(() => desk.credited.contains('s'));
      desk.push(activity('s', status: ExecutionStatus.completed, updatedAt: 9));
      await tester.waitFor(() => computer.activityOf('s')?.updatedAt == 9);
      await tester.pump();
      expect(computer.unseen('s'), isTrue);
      desk
        ..emit(started(2, 'n'))
        ..emit(added(3, agent('b', '新的回复', turnId: 'n')));
      await tester.show(find.text('新的回复'));
      expect(computer.unseen('s'), isTrue);
      desk.emit(ended(4, 'n', at: 9));
      await tester.waitFor(() => !computer.unseen('s'));
    });

    testWidgets('切换传输途径时，新连接的摘要先到也要等内容补齐', (tester) async {
      final desk = await start(tester);
      final relay = (await tester.runAsync(FakeRelay.start))!..upstream = desk.host.address;
      addTearDown(relay.close);
      desk
        ..invite = desk.host.link(addresses: []) + relay.query
        ..items['s'] = [agent('a', '上一轮')];
      final computer = (await tester.openChat([desk], find.text('上一轮'))).all.first;
      await tester.waitFor(() => desk.credited.contains('s'));
      expect(computer.client.transport, Transport.relay);
      final statuses = <ConnectionStatus>{};
      computer.addListener(() => statuses.add(computer.status));

      // 换途径期间又完成了一轮，订阅的回复说明还差两条。
      desk
        ..credited.clear()
        ..answer = ((request) => request.command is Subscribe
            ? Response(
                requestId: request.requestId,
                result: const Subscribed(streamId: 's', highWater: 3),
              )
            : null)
        ..send(HostRoutes(addresses: [desk.host.address], relay: relay.route));
      await tester.waitFor(() => computer.client.transport == Transport.direct && desk.credited.contains('s'));
      desk.push(activity('s', status: ExecutionStatus.completed, updatedAt: 9));
      await tester.waitFor(() => computer.activityOf('s')?.updatedAt == 9);
      await tester.pump();
      expect(computer.unseen('s'), isTrue);
      desk
        ..emit(added(2, agent('b', '新的回复', turnId: 'n')))
        ..emit(ended(3, 'n', at: 9));
      await tester.waitFor(() => !computer.unseen('s'));
      expect(find.text('新的回复'), findsOneWidget);
      expect(statuses, {ConnectionStatus.open});
    });

    testWidgets('看到末尾才算，往上翻时来的回复回到末尾才算', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [for (var i = 0; i < 40; i++) agent('a$i', '第 $i 段')];
      final computer = (await tester.openChat([desk], find.text('第 39 段'))).all.first;
      await tester.waitFor(() => desk.credited.contains('s'));
      expect(await finish(tester, desk, computer, 1), isTrue);

      await tester.drag(find.byType(TimelineView), const Offset(0, 300));
      await tester.pump(const Duration(seconds: 1));
      expect(await finish(tester, desk, computer, 2), isFalse);
      await tester.tapOn(find.byTooltip('回到底部'));
      expect(computer.unseen('s'), isFalse);

      // 没看到末尾就返回，仍是未读。
      await tester.drag(find.byType(TimelineView), const Offset(0, 300));
      await tester.pump(const Duration(seconds: 1));
      expect(await finish(tester, desk, computer, 3), isFalse);
      await tester.tapOn(find.byTooltip('返回'));
      expect(find.byType(SessionPage), findsNothing);
      expect(computer.unseen('s'), isTrue);
    });

    testWidgets('自动滚动离开末尾的途中不算', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [for (var i = 0; i < 40; i++) agent('a$i', '第 $i 段')];
      final computer = (await tester.openChat([desk], find.text('第 39 段'))).all.first;
      await tester.waitFor(() => desk.credited.contains('s'));
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: find.byType(TimelineView), matching: find.byType(Scrollable)).first,
          )
          .position;
      unawaited(position.animateTo(position.pixels - 300, duration: const Duration(minutes: 1), curve: Curves.linear));
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      expect(await finish(tester, desk, computer, 1), isFalse);
    });

    testWidgets('App 在后台、被别的页面盖住、断线时都不算，恢复后才算', (tester) async {
      final desk = await start(tester);
      desk
        ..sessions.add(session('other', title: '另一个对话'))
        ..items['s'] = [agent('a', '[去看](tenon://session/other)')];
      final computer = (await tester.openChat([desk], find.text('去看'))).all.first;
      await tester.waitFor(() => desk.credited.contains('s'));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(await finish(tester, desk, computer, 1), isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(computer.unseen('s'), isFalse);

      await tester.tapOn(find.text('去看'));
      expect(await finish(tester, desk, computer, 2), isFalse);
      await tester.tapOn(find.byTooltip('返回'));
      expect(computer.unseen('s'), isFalse);

      final restore = desk.cut();
      await tester.waitFor(() => computer.status != ConnectionStatus.open);
      desk
        ..credited.clear()
        ..activities = [activity('s', status: ExecutionStatus.completed, updatedAt: 3)];
      restore();
      await tester.waitFor(() => computer.activityOf('s')?.updatedAt == 3 && desk.credited.contains('s'));
      await tester.pump();
      expect(computer.unseen('s'), isTrue);
      desk.emit(ended(++seq, 'n', at: 3));
      await tester.waitFor(() => !computer.unseen('s'));
    });
  });

  group('已读：对话被盖住', () {
    final covers = <String, void Function(BuildContext)>{
      '确认框': (context) => showDialog<void>(context: context, builder: (_) => const Text('盖着')),
      '底部弹层': (context) => showModalBottomSheet<void>(context: context, builder: (_) => const Text('盖着')),
      '整窗页面': (context) => Navigator.of(
        context,
        rootNavigator: true,
      ).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('盖着')))),
    };
    for (final MapEntry(key: name, value: cover) in covers.entries) {
      testWidgets('$name盖着时来的回复不算，关掉后停在末尾才算', (tester) async {
        final desk = await start(tester);
        desk.items['s'] = [for (var i = 0; i < 40; i++) agent('a$i', '第 $i 段')];
        final computer = (await tester.openChat([desk], find.text('第 39 段'))).all.first;
        await tester.waitFor(() => desk.credited.contains('s'));

        /// 盖住后来一轮新回复，再关掉。
        Future<void> replyUnder(int at) async {
          cover(tester.element(find.byType(TimelineView)));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          desk.push(activity('s', status: ExecutionStatus.completed, updatedAt: at));
          await tester.waitFor(() => computer.activityOf('s')?.updatedAt == at);
          desk.emit(ended(at, 't$at', at: at));
          await tester.waitFor(() => computer.conversation('s').timeline!.lastEnd?.turnId == 't$at');
          await tester.pump(const Duration(seconds: 1));
          expect(computer.unseen('s'), isTrue);
          Navigator.pop(tester.element(find.text('盖着')));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(find.text('盖着'), findsNothing);
        }

        await replyUnder(2);
        expect(computer.unseen('s'), isFalse);

        await tester.drag(find.byType(TimelineView), const Offset(0, 300));
        await tester.pump(const Duration(seconds: 1));
        await replyUnder(3);
        expect(computer.unseen('s'), isTrue);
        await tester.tapOn(find.byTooltip('回到底部'));
        expect(computer.unseen('s'), isFalse);
      });
    }
  });

  testWidgets('发送途中断线时不再转圈，连上后用同一个请求核对', (tester) async {
    final desk = await start(tester);
    desk.items['s'] = [agent('a', '好')];
    await tester.openChat([desk], find.text('好'));
    final answered = desk.host.onMessage;
    Request? lost;
    desk.host.onMessage = (message, _) {
      if (message case final Request request when request.command is SendTurn) lost = request;
    };
    await tester.enterText(find.byType(TextField), '继续');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => lost != null);
    expect(find.byType(Spinner), findsOneWidget);
    desk.host.onMessage = answered;
    final restore = desk.cut();
    await tester.waitOffline();
    await tester.show(find.textContaining('连上后会自动核对'));
    expect(find.byType(Spinner), findsNothing);
    expect(find.text('继续'), findsOneWidget);
    final again = <Request>[];
    desk.answer = (request) {
      if (request.command is SendTurn) again.add(request);
      return null;
    };
    restore();
    await tester.waitFor(() => again.isNotEmpty);
    expect(again.single.requestId, lost!.requestId);
  });

  testWidgets('协议里的全部条目类型都能显示', (tester) async {
    final desk = await start(tester, height: 3000);
    const base = {'turnId': 't', 'status': 'completed'};
    const question = {...base, 'type': 'question', 'parentItemId': 'c', 'prompt': '选哪个？', 'multiSelect': false};
    final items = <Map<String, Object?>>[
      {...base, 'type': 'userMessage', 'text': '用户的话'},
      {...base, 'type': 'agentMessage', 'text': '**回复**正文'},
      {...base, 'type': 'reasoning', 'text': '先想一想'},
      {
        ...base,
        'type': 'tool',
        'kind': 'edit',
        'title': 'Edit',
        'rawInput': null,
        'locations': <Object?>[],
        'content': [
          {
            'type': 'diff',
            'path': '/a/b.dart',
            'hunks': [
              {'oldStart': 1, 'newStart': 1, 'oldText': '旧\n', 'newText': '新\n'},
            ],
            'additions': 1,
            'deletions': 1,
            'truncated': false,
          },
        ],
      },
      {
        ...base,
        'type': 'plan',
        'text': '标题\n\n说明',
        'steps': [
          {'text': '第一步', 'status': 'running'},
        ],
      },
      {...base, 'type': 'error', 'message': '出了问题', 'retryable': false},
      {...base, 'type': 'notice', 'text': '一条说明'},
      {...base, 'type': 'compaction'},
      {...base, 'type': 'compaction', 'status': 'running'},
      {...base, 'type': 'compaction', 'status': 'failed'},
      {...base, 'type': 'compaction', 'status': 'cancelled'},
      {...base, 'type': 'handoff', 'fromSessionId': 'a', 'sections': <Object?>[], 'estimatedTokens': 1},
      {...base, 'type': 'handoffTo', 'toSessionId': 'b'},
      {...base, 'type': 'contextRefresh', 'trigger': 'manual', 'sections': <Object?>[], 'estimatedTokens': 1},
      {...base, 'type': 'pluginActivity', 'pluginId': 'git', 'phase': 'turnStarting'},
      {
        ...base,
        'type': 'topicProposal',
        'topics': [
          {'id': '1', 'title': '缓存', 'message': 'm', 'toDecide': 'd'},
        ],
      },
      {
        ...base,
        'type': 'topicResult',
        'topicSessionId': 'x',
        'mainSessionId': 's',
        'revision': 1,
        'conclusion': '用内存',
        'recordPath': '/r',
      },
      {
        ...base,
        'type': 'delegation',
        'task': '跑测试',
        'notification': 'after_turn',
        'delegation': {
          'type': 'Delegation',
          'id': 'd',
          'rootSessionId': 's',
          'parentSessionId': 's',
          'depth': 1,
          'deviceId': 'x',
          'runtimeId': 'r',
          'projectId': 'p',
          'state': 'running',
          'revision': 1,
        },
      },
      {
        ...base,
        'type': 'approval',
        'status': 'expired',
        'parentItemId': 'c',
        'prompt': '要运行命令吗？',
        'options': ['allowOnce', 'deny'],
      },
      {
        ...question,
        'status': 'answered',
        'options': [
          {'id': '1', 'label': '甲'},
        ],
        'allowFreeText': false,
        'secret': false,
        'answer': {
          'selected': ['1'],
          'text': '',
        },
      },
      {
        ...question,
        'status': 'answered',
        'options': <Object?>[],
        'allowFreeText': true,
        'secret': true,
        'answer': {'selected': <Object?>[], 'text': '不该出现'},
      },
    ];
    desk.items['s'] = [
      for (final (index, item) in items.indexed) SessionItem.fromJson({...item, 'id': 'i$index'}),
    ];
    await tester.openChat([desk], find.text('用户的话'));
    for (final text in [
      '用户的话', '回复正文', '出了问题', '一条说明', '第一步', //
      '较早的内容已压缩', '正在压缩较早的内容', '较早的内容没有压缩成功', '已取消压缩较早的内容',
      '换了 Agent，对话从这里继续', '已交给另一个对话接着做', '较早的对话已整理', '插件 · 轮次开始前 · 已完成', '缓存',
      '用内存', '跑测试', '已失效 · 要运行命令吗？', '已回答：甲', '已回答：回答不显示在记录里',
    ]) {
      expect(find.text(text, findRichText: true), findsWidgets, reason: text);
    }
    expect(find.textContaining('不该出现'), findsNothing);
    await tester.tap(find.text('编辑了 b.dart +1 −1'));
    await tester.pump();
    await tester.tap(find.text('编辑 b.dart'));
    await tester.pump();
    expect(find.textContaining('+ 新', findRichText: true), findsWidgets);
  });
}

/// 两个话题的提议，第一个可以已经开始。
TopicProposalItem _proposal({String? started, String? first}) => TopicProposalItem.fromJson({
  'type': 'topicProposal',
  'id': 'p',
  'turnId': 't',
  'status': 'completed',
  'topics': [
    {
      'id': '1',
      'title': '缓存',
      'message': 'm',
      'toDecide': '放内存还是磁盘',
      'topicSessionId': ?started,
      'firstMessageStatus': ?first,
    },
    {'id': '2', 'title': '登录', 'message': 'm', 'toDecide': '要不要短信'},
  ],
});

DelegationItem _delegation({
  String state = 'running',
  Map<String, Object?> more = const {},
  Map<String, Object?> item = const {},
}) => DelegationItem.fromJson({
  'type': 'delegation',
  'id': 'work',
  'turnId': 't',
  'status': 'running',
  'task': '跑测试',
  'notification': 'after_turn',
  'delegation': {
    'type': 'Delegation',
    'id': 'd',
    'rootSessionId': 's',
    'parentSessionId': 's',
    'depth': 1,
    'deviceId': 'x',
    'runtimeId': 'r',
    'projectId': 'p',
    'state': state,
    'revision': 1,
    ...more,
  },
  ...item,
});

TopicResultItem _result(
  String conclusion, {
  String id = 'r',
  int revision = 1,
  List<String>? issues,
  bool delivered = false,
}) => TopicResultItem(
  id: id,
  status: 'completed',
  topicSessionId: 'topic',
  mainSessionId: 's',
  revision: revision,
  conclusion: conclusion,
  openIssues: issues,
  deliveredToTurnId: delivered ? 'x' : null,
  recordPath: '/topics/a',
);
