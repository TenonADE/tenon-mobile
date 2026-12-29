import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/content_cache.dart';
import 'package:tenon_mobile/state/outbox.dart';
import 'package:tenon_mobile/state/tasks.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late FakeDesk desk;
  late Computers computers;

  setUp(() async {
    useRealNetwork();
    folder = Directory.systemTemp.createTempSync('tenon-chats');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => call.method == 'getApplicationCacheDirectory' ? folder.path : '${folder.path}/support',
    );
    desk = await FakeDesk.start();
    computers = await Computers.load();
  });

  tearDown(() async {
    computers.dispose();
    await desk.host.close();
    await folder.delete(recursive: true);
  });

  test('4.9 秒连上不提示，反复失败和换网不延长缓冲，后台不计时', () async {
    final computer = await computers.pair(desk.host.link());
    await until(() => computer.live);
    computer.client.close();
    fakeAsync((clock) {
      final status = computer.client.onStatus;
      status(ConnectionStatus.reconnecting, null);
      clock.elapse(const Duration(milliseconds: 4900));
      expect(computer.showOffline, isFalse);
      expect(computer.usable, isFalse);
      status(ConnectionStatus.open, null);
      clock.elapse(const Duration(seconds: 1));
      expect(computer.showOffline, isFalse);

      status(ConnectionStatus.reconnecting, null);
      clock.elapse(const Duration(seconds: 4));
      computers.pause();
      clock.elapse(const Duration(minutes: 1));
      expect(computer.showOffline, isFalse);
      computers.resume();
      for (var i = 0; i < 4; i++) {
        clock.elapse(const Duration(seconds: 1));
        status(ConnectionStatus.reconnecting, null);
        computers.networkChanged();
      }
      clock.elapse(const Duration(milliseconds: 999));
      expect(computer.showOffline, isFalse);
      clock.elapse(const Duration(milliseconds: 1));
      expect(computer.showOffline, isTrue);
      status(ConnectionStatus.reconnecting, null);
      expect(computer.showOffline, isTrue);
      computers.pause();
      computers.resume();
      expect(computer.showOffline, isFalse);
      status(ConnectionStatus.untrusted, null);
      expect(computer.showOffline, isTrue);
    });
  });

  test('未同步时返回前台只重新缓冲提示，读到新列表前不恢复运行标记', () async {
    desk.sessions = [session('s')];
    desk.activities = [activity('s', status: ExecutionStatus.running)];
    final computer = await computers.pair(desk.host.link());
    await until(() => computer.live);
    computer.client.close();
    fakeAsync((clock) {
      computer.client.onStatus(ConnectionStatus.reconnecting, null);
      clock.elapse(const Duration(seconds: 5));
      expect(computers.tasks().find('s')!.status, TaskStatus.stale);
      computers.pause();
      computers.resume();
      expect(computer.showOffline, isFalse);
      expect(computers.tasks().find('s')!.status, TaskStatus.stale);
      expect(computer.conversation('s').showLive, isFalse);
      clock.elapse(const Duration(seconds: 5));
      expect(computer.showOffline, isTrue);
    });
    computer.client.start();
    await until(() => computer.live);
    expect(computers.tasks().find('s')!.status, TaskStatus.running);
  });

  testWidgets('冷启动展示缓存，收到真实快照前不标已读、不发队列、不清草稿', (tester) async {
    tester.usePhone();
    final answer = desk.host.onMessage;
    await tester.runAsync(() async {
      desk
        ..sessions = [
          session(
            's',
            title: '上次的标题',
            more: {
              'group': {'id': 'g', 'name': '分组', 'updatedAt': 1},
            },
          ),
          session('other'),
        ]
        ..runtimes = [runtime('r', harness: 'codex')]
        ..entities['s'] = [turn('t', ExecutionStatus.running)]
        ..items['s'] = [for (var i = 0; i < 51; i++) user('u$i', '历史消息'), agent('a', '上次的')];
      final computer = await computers.pair(desk.host.link());
      await until(() => computer.live && computer.projects.isNotEmpty && computer.runtimes.isNotEmpty);
      final chat = computer.conversation('s')..open(opened: computer.sessions!.first);
      await until(() => desk.credited.contains('s'));
      desk.emit(delta(2, 'a', '消息'));
      desk.emit(ended(3, 't'));
      desk.push(activity('s', status: ExecutionStatus.completed));
      await until(() => chat.timeline?.lastEnd != null && computer.unseen('s'));
      chat.close(page: true);
      chat.draft.text = '未提交';
      chat.box.items.add(Queued(id: 'q', text: '待发', files: [], partners: []));
      await computer.cache.flush();
      computers.pause();
      computers.dispose();
      desk.host.onMessage = (_, _) {};
      desk.commands.clear();
      computers = await Computers.load();
    });
    final computer = computers.all.single;
    final chat = computer.conversation('s');
    expect(computer.live, isFalse);
    expect(computer.projects.first.name, 'tenon');
    expect(computer.harnesses['r'], 'codex');
    expect(computer.sessions, hasLength(2));
    expect(computer.sessions!.first.group?.name, '分组');
    expect(computers.tasks().find('s')!.status, TaskStatus.unread);
    await tester.pumpWidget(TenonApp(computers));
    await tester.pump();
    expect(find.text('正在连接'), findsOneWidget);
    await tester.tapOn(find.text('上次的标题'));
    await tester.show(find.text('上次的消息'));
    expect(chat.timeline, isNull);
    expect(chat.displayTimeline!.before, 'u2');
    expect(chat.draft.text, '未提交');
    expect(chat.box.items.single.text, '待发');
    expect(chat.canSend, isFalse);
    expect(computer.unseen('s'), isTrue);
    expect(desk.commands, isEmpty);

    Request? held;
    await tester.runAsync(() async {
      desk.host.onMessage = answer;
      desk.sessions = [session('s', title: '新标题')];
      desk.answer = (request) {
        if (request.command is! GetSnapshot) return null;
        held = request;
        return const Pong();
      };
      computer.client.reconnect();
    });
    await tester.waitFor(() => computer.live && held != null);
    expect(computer.sessions!.single.title, '新标题');
    await chat.loadOlder();
    expect(desk.commands.whereType<GetSnapshot>().single.before, isNull);
    expect(computer.unseen('s'), isTrue);
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    expect(chat.draft.text, '未提交');
    desk.send(
      Response(
        requestId: held!.requestId,
        result: snapshot(3, [agent('a', '电脑的新消息')], running: 'next'),
      ),
    );
    await tester.show(find.text('电脑的新消息'));
    expect(find.text('上次的消息'), findsNothing);
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    expect(chat.timeline!.rows, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(computer.cache.flush);
  });

  test('最近打开的 20 个对话各留最后 50 条，归档和删除时清理，移除后迟到写入无效', () async {
    desk.sessions = [for (var i = 0; i < 21; i++) session('s$i')];
    desk.items['s20'] = [
      for (var i = 0; i < 53; i++) user('m$i', '一条消息'),
      const UserMessageItem(
        id: 'file',
        turnId: 't',
        status: 'completed',
        text: '最后一条',
        attachments: [Attachment(id: 'photo', name: 'private.jpg', mimeType: 'image/jpeg', size: 1)],
      ),
    ];
    final computer = await computers.pair(desk.host.link());
    await until(() => computer.live);
    for (final s in computer.sessions!) {
      computer.conversation(s.id).open(opened: s);
    }
    await until(() => desk.credited.length == 21);
    final chat = computer.conversation('s20');
    await chat.loadOlder();
    expect(chat.timeline!.item('m0'), isNotNull);
    await computer.cache.flush();
    final file = folder.listSync().single as File;
    final raw = await file.readAsString();
    expect(raw, isNot(contains('private.jpg')));
    expect((await const FlutterSecureStorage().readAll()).toString(), isNot(contains('最后一条')));
    final read = ContentCache(computers.vault, computer.host);
    expect((await read.read())!.chats.sessions, hasLength(21));
    expect(read.pages.keys, hasLength(20));
    expect(read.pages.containsKey('s0'), isFalse);
    expect(read.pages['s20']!.items, hasLength(50));
    expect(read.pages['s20']!.items.first.id, 'm4');
    desk.archive('s20', true);
    await until(() => computer.sessions!.length == 20);
    desk.changeSessions(desk.sessions.skip(2).toList());
    await until(() => computer.sessions!.length == 18);
    await computer.cache.flush();
    final pages = (jsonDecode(await file.readAsString()) as Map)['pages'] as List;
    expect(pages.map((p) => p['sessionId']), isNot(contains('s20')));
    expect(pages.map((p) => p['sessionId']), isNot(contains('s1')));
    computer.cache.changed();
    unawaited(computer.cache.flush());
    await computers.remove(computer);
    computer.cache.changed();
    await computer.cache.flush();
    expect(folder.listSync(), isEmpty);
  });

  test('坏文件和旧版本不恢复', () async {
    final computer = await computers.pair(desk.host.link());
    await until(() => computer.live);
    await computer.cache.flush();
    final file = folder.listSync().single as File;
    final saved = jsonDecode(await file.readAsString()) as Map;
    for (final content in ['{', jsonEncode(saved..['version'] = 0)]) {
      await file.writeAsString(content);
      expect(await ContentCache(computers.vault, computer.host).read(), isNull);
    }
  });

  test('需要同意时不写入，同意后保存，忘记电脑时删除', () async {
    computers.dispose();
    computers = await Computers.load(askToSave: true);
    final computer = await computers.pair(desk.host.link());
    await until(() => computer.live);
    await computer.cache.flush();
    expect(folder.listSync(), isEmpty);
    await computers.vault.keep();
    computer.cache.changed();
    await computer.cache.flush();
    expect(folder.listSync(), hasLength(1));
    await computers.remove(computer);
    expect(folder.listSync(), isEmpty);
    expect(computers.vault.keeps, isFalse);
  });
}
