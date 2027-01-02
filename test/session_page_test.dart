import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/needs_you.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

ActivitySummary _ended(String id, int seq, {ExecutionStatus status = ExecutionStatus.completed}) =>
    ActivitySummary(sessionId: id, waitingCount: 0, status: status, updatedAt: seq, endedSeq: seq);

/// 让测试电脑协商共享已读，更新列表属性并通知已订阅的手机。
void _reads(FakeDesk desk, {bool sync = true, String? fail}) {
  if (sync) {
    final answer = desk.host.onMessage!;
    desk.host.onMessage = (message, send) => answer(message, (reply) {
      if (reply is Welcome) {
        reply = Welcome.fromJson({
          ...reply.toJson(),
          'features': {...reply.features!.toJson(), 'readSync': true},
        });
      }
      send(reply);
    });
  }
  desk.answer = (request) {
    if (request.command case UpdateSession(:final sessionId, :final archived, :final readSeq, :final snoozedUntil)) {
      if (sessionId == fail) {
        return Error(
          requestId: request.requestId,
          error: const CommandError(code: 'Forbidden', message: 'denied'),
        );
      }
      final before = desk.sessions.firstWhere((s) => s.id == sessionId);
      final values = before.toJson();
      if (archived != null) values['archived'] = archived;
      if (readSeq != null) values['readSeq'] = readSeq.value;
      if (snoozedUntil != null) values['snoozedUntil'] = snoozedUntil.value;
      values.removeWhere((_, value) => value == null);
      final next = Session.fromJson(values);
      desk.changeSessions([for (final s in desk.sessions) s == before ? next : s]);
      return Response(requestId: request.requestId, result: next);
    }
    return null;
  };
}

/// 有没有看过由会话页按滚动位置、前后台和遮挡判断，只能在界面里测。
void main() {
  /// 一台带着会话 `s` 的电脑。
  Future<FakeDesk> start(WidgetTester tester) async {
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    return desk..sessions = [session('s', title: '主对话')];
  }

  testWidgets('横图加载后不滑动也会读取新露出的图片，屏外图片不读', (tester) async {
    final desk = await start(tester);
    final bytes = image.encodePng(image.Image(width: 5, height: 1));
    Attachment file(String id) => Attachment(id: id, name: '$id.png', size: bytes.length, mimeType: 'image/png');
    final reads = <String>[];
    desk.answer = (request) {
      if (request.command case ReadAttachment(:final attachmentId)) {
        reads.add(attachmentId);
        return Response(
          requestId: request.requestId,
          result: AttachmentData(attachment: file(attachmentId), offset: 0, data: base64Encode(bytes)),
        );
      }
      return null;
    };
    desk.items['s'] = [
      for (var i = 1; i <= 20; i++)
        UserMessageItem(id: '$i', turnId: '$i', status: 'completed', attachments: [file('$i')], text: ''),
    ];
    await tester.openChat([desk], find.byType(TimelineView));
    // 初始方形占位只能露出三四张，变成横图后能看见倒数第六张。
    await tester.waitFor(() => reads.contains('15'));
    expect(reads, isNot(contains('1')));
    expect(reads.toSet(), hasLength(reads.length));
  });

  testWidgets('填表单时点另一格，字进到新格，原来那格收成文字', (tester) async {
    const form =
        '```ui form\ntitle: 发布信息\n\n| 字段 | 选项 | 默认 | 提示 |\n| --- | --- | --- | --- |\n'
        '| 版本 | | | 填版本 |\n| 说明 | | | 填说明 |\n```';
    final desk = await start(tester);
    desk.items['s'] = [user('u', '开始'), agent('m', form, status: ItemStatus.completed)];
    await tester.openChat([desk], find.text('填版本'));
    final input = tester.testTextInput;
    await tester.tapOn(find.text('填版本'));
    input.enterText('1.0');
    input.log.clear();
    await tester.tapOn(find.text('填说明'));
    input.enterText('修复');
    await tester.pump();
    expect(find.widgetWithText(TextField, '修复'), findsOneWidget);
    expect(find.widgetWithText(TextField, '1.0'), findsNothing);
    expect(find.text('1.0'), findsOneWidget);
    expect(input.log.map((call) => call.method), isNot(contains('TextInput.hide')));
  });

  group('已读同步', () {
    test('共享位置优先于首次列表的本机记录，其他设备读过后未读和失败待办一起消失', () async {
      useRealNetwork();
      final desk = await FakeDesk.start();
      _reads(desk);
      List<Session> chats(int seq) => [
        for (final id in ['done', 'failed', 'running']) session(id, more: {'readSeq': seq}),
        session('legacy'),
      ];
      desk
        ..sessions = chats(2)
        ..activities = [
          _ended('done', 5),
          _ended('failed', 6, status: ExecutionStatus.failed),
          activity('running', status: ExecutionStatus.running),
          _ended('legacy', 3),
        ];
      final computers = await pairAll([desk]);
      final computer = computers.all.single;
      expect(computer.unseen('done'), isTrue);
      expect(computer.unseen('running'), isFalse);
      expect(computer.unseen('legacy'), isFalse);
      expect(needsYou(computers.tasks()).single.task.session.id, 'failed');
      desk.push(_ended('legacy', 9));
      await until(() => computer.unseen('legacy'));
      desk.changeSessions(chats(6));
      await until(() => !computer.unseen('done'));
      expect(needsYou(computers.tasks()), isEmpty);
      await computer.markSeen(computer.activityOf('done'));
      await computer.markSeen(computer.activityOf('failed'));
      expect(desk.commands.whereType<UpdateSession>(), isEmpty);
    });

    test('自动已读只发一次，失败后可重试，断线不写，成功也不改本机记录', () async {
      useRealNetwork();
      final desk = await FakeDesk.start()
        ..sessions = [session('s')];
      _reads(desk, fail: 's');
      final computers = await pairAll([desk]);
      final computer = computers.all.single;
      final before = await computers.vault.seen();
      final result = _ended('s', 7);
      desk.push(result);
      await until(() => computer.unseen('s'));
      final first = computer.markSeen(result);
      expect(await computer.markSeen(result), isFalse);
      expect(await first, isFalse);
      expect(computer.unseen('s'), isTrue);
      final sent = desk.commands.whereType<UpdateSession>();
      expect(sent.single.readSeq?.value, 7);
      _reads(desk, sync: false);
      expect(await computer.markSeen(result), isTrue);
      await until(() => !computer.unseen('s'));
      expect(await computers.vault.seen(), before);
      desk.cut();
      await until(() => !computer.live);
      expect(await computer.markSeen(_ended('s', 8)), isFalse);
      expect(await computer.markRead('s'), isNull);
      expect(sent, hasLength(2));
    });

    for (final sync in [false, true]) {
      test('手动已读同时清到期提醒，撤销恢复位置和提醒，恢复归档也按已读处理，readSync=$sync', () async {
        useRealNetwork();
        final desk = await FakeDesk.start();
        _reads(desk, sync: sync);
        desk.sessions = [
          session('s', more: {'snoozedUntil': 1}),
          session('archived', more: {'archived': true}),
        ];
        final computers = await pairAll([desk]);
        final computer = computers.all.single;
        final before = await computers.vault.seen();
        desk.push(_ended('s', 10));
        await until(() => computer.unseen('s'));
        final undo = await computer.markRead('s');
        if (!sync) expect(await computers.vault.seen(), isNot(before));
        final sent = desk.commands.whereType<UpdateSession>();
        expect(sent.single.readSeq?.value, sync ? 10 : null);
        expect(sent.single.snoozedUntil, isNotNull);
        expect(sent.single.snoozedUntil!.value, isNull);
        await until(() => !computer.unseen('s') && computer.sessions!.single.snoozedUntil == null);
        await undo!();
        await until(() => computer.unseen('s') && computer.sessions!.single.snoozedUntil == 1);
        expect(sent.last.readSeq != null, sync);
        expect(sent.last.readSeq?.value, isNull);
        expect(await computers.vault.seen(), before);
        final archived = _ended('archived', 11);
        desk.push(archived);
        await computer.restoreArchived(desk.sessions.last, archived);
        await until(() => computer.sessions!.length == 2);
        expect(computer.unseen('archived'), isFalse);
        expect(sent.last.archived, isFalse);
        expect(sent.last.readSeq?.value, sync ? 11 : null);
      });

      testWidgets('归档再撤销保留已读，readSync=$sync', (tester) async {
        final desk = await start(tester);
        _reads(desk, sync: sync);
        desk.sessions = [
          session('s', title: '已看过', more: {if (sync) 'readSeq': 7}),
        ];
        desk.activities = [_ended('s', 7)];
        final computers = await tester.pairWith([desk]);
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          computers.dispose();
          await tester.runAsync(desk.host.close);
        });
        final computer = computers.all.single;
        await tester.waitFor(() => computer.live);
        expect(computer.unseen('s'), isFalse);
        await tester.pumpWidget(TenonApp(computers));
        await tester.show(find.text('已看过'));
        await tester.longPress(find.text('已看过'));
        await tester.tapOn(find.text('归档'));
        await tester.waitFor(() => computer.sessions!.isEmpty);
        await tester.tapOn(find.text('撤销'));
        await tester.waitFor(() => computer.sessions!.isNotEmpty);
        expect(computer.unseen('s'), isFalse);
        expect(desk.commands.whereType<UpdateSession>().map((c) => c.archived), [true, false]);
      });
    }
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

    testWidgets('断线时停在末尾，重连拿到实时列表后自动补记一次', (tester) async {
      final desk = await start(tester);
      _reads(desk);
      desk.items['s'] = [agent('a', '已完成')];
      final computer = (await tester.openChat([desk], find.text('已完成'))).all.single;
      await tester.waitFor(() => desk.credited.contains('s'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      desk.push(_ended('s', 2));
      desk.emit(ended(2, 't', at: 2));
      await tester.waitFor(() => computer.conversation('s').timeline?.lastEnd != null && computer.unseen('s'));
      final restore = desk.cut();
      await tester.waitFor(() => !computer.live);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      final sent = desk.commands.whereType<UpdateSession>();
      expect(sent, isEmpty);
      expect(computer.unseen('s'), isTrue);
      restore();
      _reads(desk);
      await tester.waitFor(() => computer.live && !computer.unseen('s'));
      expect(sent.single.readSeq?.value, 2);
      // 重连由组件测试的假时钟触发，先让 WebSocket 收到断开，释放心跳定时器。
      desk.cut();
      await tester.waitFor(() => !computer.live);
    });

    testWidgets('全部已读只处理待查看顶层，跳过离线，部分失败也能撤销成功的对话', (tester) async {
      final desk = await start(tester);
      final offline = (await tester.runAsync(() => FakeDesk.start(name: '离线电脑')))!;
      _reads(desk, fail: 'bad');
      _reads(offline);
      offline
        ..sessions = [
          session('offline', more: {'readSeq': 1}),
        ]
        ..activities = [_ended('offline', 4)];
      desk
        ..sessions = [
          session('s', title: '主对话', more: {'readSeq': 1, 'snoozedUntil': 1}),
          session(
            'child',
            more: {
              'readSeq': 1,
              'delegatedFrom': {'sessionId': 's', 'delegationId': 'd'},
            },
          ),
          session('pin', pinned: true, more: {'readSeq': 1}),
          session('error', title: '失败对话', more: {'readSeq': 1}),
          session('bad', more: {'readSeq': 1}),
          session('new'),
        ]
        ..activities = [
          for (final id in ['s', 'child', 'pin', 'bad']) _ended(id, 4),
          _ended('error', 4, status: ExecutionStatus.failed),
        ];
      final computers = await tester.pairWith([desk, offline]);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        computers.dispose();
        await tester.runAsync(() => Future.wait([desk.host.close(), offline.host.close()]));
      });
      await tester.waitFor(() => computers.all.every((c) => c.live));
      final computer = computers.all.first;
      offline.cut();
      desk.push(_ended('new', 6));
      await tester.waitFor(() => !computers.all.last.live && computer.unseen('new'));
      computers.view.activity = true;
      await tester.pumpWidget(TenonApp(computers));
      await tester.tapOn(find.text('全部已读'));
      await tester.show(find.textContaining('修改失败'));
      final sent = desk.commands.whereType<UpdateSession>();
      expect(sent.map((c) => c.sessionId), unorderedEquals(['s', 'bad', 'new']));
      expect(offline.commands.whereType<UpdateSession>(), isEmpty);
      expect(computers.all.last.unseen('offline'), isTrue);
      expect(computer.unseen('bad'), isTrue);
      expect(computer.unseen('s'), isFalse);
      expect(computer.unseen('new'), isFalse);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.show(find.text('已将 2 个对话标为已读'));
      await tester.tapOn(find.text('撤销'));
      await tester.waitFor(() => computer.unseen('s') && computer.unseen('new'));
      expect(sent, hasLength(5));
      final undo = sent.skip(3).firstWhere((c) => c.sessionId == 's');
      expect(undo.readSeq!.value, 1);
      expect(undo.snoozedUntil!.value, 1);
      expect(sent.skip(3).firstWhere((c) => c.sessionId == 'new').readSeq!.value, isNull);

      await tester.longPress(find.text('失败对话'));
      await tester.tapOn(find.text('标为已读'));
      await tester.waitFor(() => !computer.unseen('error'));
      expect(sent.last.sessionId, 'error');
      expect(sent.last.readSeq?.value, 4);
    });

    testWidgets('分栏自动看过留在待查看，全部已读立即移走，撤销后不反复写回', (tester) async {
      final desk = await start(tester);
      tester.view.physicalSize = const Size(1024 * 3, 768 * 3);
      _reads(desk);
      desk.items['s'] = [agent('a', '右栏消息')];
      final computers = await tester.openChat([desk], find.text('右栏消息'));
      final computer = computers.all.single;
      computers.view.activity = true;
      await tester.waitFor(() => desk.credited.contains('s'));
      desk.push(_ended('s', 2));
      desk.emit(ended(2, 't', at: 2));
      await tester.waitFor(() => computer.sessions!.single.readSeq == 2);
      await tester.tapOn(find.text('全部已读'));
      await tester.show(find.text('已将 1 个对话标为已读'));
      expect(find.text('待查看'), findsNothing);
      await tester.tapOn(find.text('撤销'));
      await tester.show(find.text('待查看'));
      // 另一个设备撤销已读，页面仍停在同一轮末尾。
      desk.changeSessions([session('s', title: '主对话')]);
      await tester.waitFor(() => computer.unseen('s'));
      await tester.pumpAndSettle();
      expect(desk.commands.whereType<UpdateSession>(), hasLength(1));
      expect(computer.unseen('s'), isTrue);
    });

    testWidgets('看到末尾才算，往上翻时来的回复回到末尾才算', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [for (var i = 0; i < 25; i++) agent('a$i', '第 $i 段')];
      final computers = await tester.openChat([desk], find.text('第 24 段'));
      final computer = computers.all.first;
      await tester.waitFor(() => desk.credited.contains('s'));
      expect(await finish(tester, desk, computer, 1), isTrue);

      await tester.drag(find.byType(TimelineView), const Offset(0, 300));
      await tester.pump(const Duration(seconds: 1));
      // 分界线靠近第一条时，不能多滚出一屏空白。
      final view = find.byType(TimelineView);
      for (final cards in [true, false]) {
        computers.appearance.replyCards = cards;
        await tester.pumpAndSettle();
        if (!cards) {
          await tester.drag(view, const Offset(0, 300));
          await tester.pumpAndSettle();
        }
        final position = tester
            .state<ScrollableState>(find.descendant(of: view, matching: find.byType(Scrollable)).first)
            .position;
        position.jumpTo(position.minScrollExtent);
        await tester.pumpAndSettle();
        final top = tester.getTopLeft(find.byKey(const ValueKey('a0'))).dy - tester.getTopLeft(view).dy;
        expect(top, closeTo(tester.widget<TimelineView>(view).inset, 0.1));
      }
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
}
