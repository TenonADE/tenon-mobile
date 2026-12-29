import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/batch_draft.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/drafts.dart';
import 'package:tenon_mobile/state/uploads.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesk desk;
  late Computers computers;
  late Conversation chat;

  Future<void> start({bool asking = false}) async {
    useRealNetwork();
    desk = await FakeDesk.start();
    desk
      ..sessions = [session('s', title: '主对话'), session('other', title: '另一个')]
      ..runtimes = [runtime('r', harness: 'grok')]
      ..entities['s'] = [turn('a', ExecutionStatus.running)]
      ..items['s'] = [agent('m', '开始'), if (asking) batch('q')];
    computers = await pairAll([desk]);
    chat = await openSession(computers, desk);
  }

  test('排队与发送中分别重启，离开页面后核对原请求，配置、附件、搭档和回答不变', () async {
    await start(asking: true);
    final computer = computers.all.single;
    const config = SessionConfig(
      modelId: 'deep',
      options: {'effort': 'high'},
      permissionMode: .approvalRequired,
      planMode: true,
    );
    chat.configure(computer.sessions!.first, config);
    final file = UploadFile('notes.txt', Uint8List(8));
    chat.uploads.add(file);
    await until(() => chat.uploads.ready);
    chat.pick(chat.timeline!.openBatch!, 0, (_) => const BatchPick(choice: 1));
    chat.draft
      ..partners = const [PartnerRef(id: 'p', name: '伙伴')]
      ..text = '@伙伴 帮忙';
    await chat.send();
    final id = chat.box.items.single.id;
    chat.configure(computer.sessions!.first, const SessionConfig(modelId: 'small'));
    chat.draft.text = '未发送的草稿';
    chat.close(page: true);
    computers.pause();
    await settle();
    computer.client.close();
    final requests = <Request>[];
    final answer = desk.host.onMessage!;
    desk.host.onMessage = (message, send) {
      if (message is Request && message.command is SendTurn) {
        requests.add(message);
        if (requests.length == 1) return;
      }
      answer(message, send);
    };
    desk.entities['s'] = [turn('a', ExecutionStatus.completed)];
    final second = await Computers.load();
    await until(() => requests.isNotEmpty);
    final pending = second.all.single.conversation('s')
      ..pump()
      ..pump();
    expect(requests, hasLength(1));
    final first = requests.single.command as SendTurn;
    expect(first.sessionId, 's');
    expect(first.text, '@伙伴 帮忙');
    expect(first.attachments, [file.id]);
    expect(first.partners!.single.name, '伙伴');
    expect(first.answers!.results.first.option, 1);
    expect(first.config!.toJson(), config.toJson());
    expect(requests.single.requestId, id);
    desk.cut();
    await until(() => pending.interrupted);
    second.dispose();
    desk.host.onMessage = answer;
    desk.answer = (request) {
      if (request.command is! SendTurn) return null;
      requests.add(request);
      return Response(requestId: request.requestId, result: turn('next', ExecutionStatus.running));
    };
    final third = await Computers.load();
    addTearDown(third.dispose);
    await until(() => requests.length >= 2 && third.all.single.conversation('s').box.items.isEmpty);
    expect(requests.last.toJson(), requests.first.toJson());
    expect(requests.map((r) => r.requestId).toSet(), {id});
    expect(third.all.single.conversation('s').draft.text, '未发送的草稿');
    expect(third.all.single.conversation('other').box.items, isEmpty);
    expect(requests, hasLength(2));
  });

  test('退回修改合并新草稿、两组附件和搭档，重启不复活已退回的消息', () async {
    await start();
    final computer = computers.all.single;
    final files = [UploadFile('first', Uint8List(4)), UploadFile('second', Uint8List(5))];
    for (final (index, file) in files.indexed) {
      chat.uploads.add(file);
      await until(() => chat.uploads.ready);
      chat.draft
        ..partners = [PartnerRef(id: '$index', name: '人$index')]
        ..text = '@人$index';
      if (index == 0) await chat.send();
    }
    chat.remove(chat.box.items.single, edit: true);
    expect(chat.draft.text, '@人0\n@人1');
    expect(chat.draft.partners.map((p) => p.id), ['0', '1']);
    expect(chat.uploads.files, files);
    await settle();
    final drafts = await Drafts.load(computers.vault);
    final restored = drafts.box(computer.host.id, 's');
    expect(restored.items, isEmpty);
    expect(restored.files.map((f) => f.id), files.map((f) => f.id));
    expect(drafts.of(computer.host.id, 's')!.text, chat.draft.text);
  });

  test('另一个标签页移除了排队的消息，这一页能看出要重新载入', () async {
    await start();
    final here = await Drafts.load(computers.vault);
    expect(await here.outdated(), isFalse);
    chat.draft.text = '排队的话';
    await chat.send();
    expect(await here.outdated(), isTrue);
    final there = await Drafts.load(computers.vault);
    expect(await there.outdated(), isFalse);
    chat.remove(chat.box.items.single);
    await settle();
    expect(await there.outdated(), isTrue);
  });

  test('开着的对话已归档时照常发送，断线后也核对', () async {
    await start();
    final computer = computers.all.single;
    desk.emit(ended(2, 'a'));
    await until(() => !chat.running);
    desk.changeSessions([session('other')]);
    await until(() => computer.sessions!.length == 1);
    final requests = <String>[];
    desk.answer = (request) {
      if (request.command is! SendTurn) return null;
      requests.add(request.requestId);
      if (requests.length > 1) {
        return Response(requestId: request.requestId, result: turn('b', ExecutionStatus.running));
      }
      Future.microtask(desk.host.sockets.last.close);
      return const Pong();
    };
    chat.draft.text = '接着说';
    expect(chat.canSend, isTrue);
    unawaited(chat.send());
    await until(() => requests.length == 2 && !chat.sending);
    expect(requests.toSet(), hasLength(1));
    expect(chat.draft.text, isEmpty);
  });

  test('后台不发，归档或移除电脑保留原队列，只有原电脑和对话恢复才推进', () async {
    await start();
    final computer = computers.all.single;
    chat.draft.text = '给原对话';
    await chat.send();
    final id = chat.box.items.single.id;
    computers.pause();
    desk.emit(ended(2, 'a'));
    await until(() => !chat.running);
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    desk.changeSessions([session('other')]);
    await until(() => computer.sessions!.length == 1);
    computers.resume();
    await settle();
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    await computers.remove(computer);
    final drafts = await Drafts.load(computers.vault);
    expect(drafts.box('another-host', 's').items, isEmpty);
    expect(drafts.box(computer.host.id, 's').items.single.id, id);
  });

  test('回到前台自动发送，暂停时可以手动先发一条，其余等继续', () async {
    await start();
    // 真正的 SendTurn 返回 Turn，响应可能比订阅里的 TurnStarted 先到。
    desk.answer = (request) => switch (request.command) {
      SendTurn(:final text) => Response(
        requestId: request.requestId,
        result: turn(switch (text) {
          '第一条' => 'b',
          '第三条' => 'c',
          _ => 'd',
        }, ExecutionStatus.running),
      ),
      _ => null,
    };
    for (final text in ['第一条', '第二条', '第三条']) {
      chat.draft.text = text;
      await chat.send();
    }
    computers.pause();
    desk.emit(ended(2, 'a'));
    await until(() => !chat.running);
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    computers.resume();
    await until(() => chat.box.items.length == 2);
    expect(desk.commands.whereType<SendTurn>(), hasLength(1));
    desk.emit(started(3, 'b'));
    desk.emit(ended(4, 'b', status: EndStatus.failed));
    await until(() => chat.box.paused);
    chat.sendNow(chat.box.items.last);
    await until(() => chat.box.items.length == 1);
    expect(chat.box.paused, isTrue);
    expect(chat.box.items.single.text, '第二条');
    desk.emit(started(5, 'c'));
    desk.emit(ended(6, 'c'));
    await until(() => chat.timeline!.lastEnd?.turnId == 'c');
    expect(chat.box.paused, isTrue);
    chat.pump(resume: true);
    await until(() => chat.box.items.isEmpty);
    expect(desk.commands.whereType<SendTurn>().map((turn) => turn.text), ['第一条', '第三条', '第二条']);
  });
}
