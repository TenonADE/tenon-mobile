import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/reply_ask.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

const _card = '```ui choice\ntitle: 先做哪一种？\n\n| 选项 |\n| --- |\n| 先改手机 |\n| 先改桌面 |\n```';
const _answer = '先做哪一种？先改手机';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesk desk;
  late Computers computers;
  late Conversation chat;

  Future<void> start({bool running = false, bool steer = true, List<SessionItem> more = const []}) async {
    useRealNetwork();
    desk = await FakeDesk.start();
    desk
      ..sessions = [_session]
      ..runtimes = [runtime('r', harness: 'grok', steer: steer)]
      ..entities['s'] = [turn('t', running ? ExecutionStatus.running : ExecutionStatus.completed)]
      ..items['s'] = [user('u', '开始'), agent('m', _card, status: ItemStatus.completed), ...more];
    computers = await pairAll([desk]);
    chat = await openSession(computers, desk);
  }

  AskPhase phase([String id = 'm']) => chat.askState(id, 0).phase;
  Iterable<String> sent() => desk.commands.whereType<SendTurn>().map((command) => command.text);

  test('作为普通消息发出，途中和收下后都不能再答，输入框里的草稿不动', () async {
    await start();
    desk.answer = (request) => request.command is SendTurn
        ? Response(requestId: request.requestId, result: turn('b', ExecutionStatus.running))
        : null;
    chat.draft.text = '写到一半';
    expect(phase(), AskPhase.open);
    final seen = <AskPhase>{};
    chat.addListener(() => seen.add(phase()));
    chat.sendAsk('m', _answer);
    chat.sendAsk('m', _answer);
    await until(() => chat.box.items.isEmpty);
    expect(phase(), AskPhase.sending);
    desk.emit(started(2, 'b'));
    desk.emit(
      ItemAdded(
        seq: 3,
        sessionId: 's',
        item: user('a', _answer, turnId: 'b'),
      ),
    );
    await until(() => phase() == AskPhase.answered);
    expect(chat.askState('m', 0).values, ['先改手机']);
    expect(seen, {AskPhase.sending, AskPhase.answered});
    expect(sent(), [_answer]);
    expect(chat.draft.text, '写到一半');
  });

  test('卡片插话送达不明时保留卡片填写，不改草稿也不自动重发', () async {
    await start(running: true);
    desk.answer = (request) => request.command is SteerTurn
        ? Error(
            requestId: request.requestId,
            error: const CommandError(code: 'SteerUnconfirmed', message: 'Missing confirmation'),
          )
        : null;
    final ask = ReplyAsk.find(_card).single;
    chat.askDraft('m', 0, ask).put(0, '先改手机');
    chat.draft.text = '写到一半';
    await chat.sendAsk('m', _answer);
    expect(chat.failure?.unconfirmed, isTrue);
    desk.emit(ended(2, 't'));
    await until(() => !chat.running);
    expect(chat.draft.text, '写到一半');
    expect(chat.askDraft('m', 0, ask).value, ['先改手机']);
    expect(chat.box.items, isEmpty);
    expect(sent(), isEmpty);
    expect(desk.commands.whereType<SteerTurn>(), hasLength(1));
  });

  test('正在跑时插话，不能插话时排队，移除后又能答', () async {
    await start(running: true);
    chat.sendAsk('m', _answer);
    await until(() => chat.box.items.isEmpty);
    expect(desk.commands.whereType<SteerTurn>().single.text, _answer);

    await start(running: true, steer: false);
    chat.sendAsk('m', _answer);
    expect(phase(), AskPhase.queued);
    expect(chat.queue.single.text, _answer);
    chat.remove(chat.queue.single, edit: true);
    expect(phase(), AskPhase.open);
    expect(chat.draft.text, _answer);
  });

  test('没被收下时留在队列里，可以接着发', () async {
    await start();
    var refuse = true;
    desk.answer = (request) => request.command is! SendTurn
        ? null
        : refuse
        ? Error(
            requestId: request.requestId,
            error: const CommandError(code: 'TargetOffline', message: 'Offline'),
          )
        : Response(requestId: request.requestId, result: turn('b', ExecutionStatus.running));
    chat.sendAsk('m', _answer);
    await until(() => chat.box.paused);
    expect(phase(), AskPhase.queued);
    expect(chat.failure, isNotNull);
    expect(chat.draft.text, isEmpty);
    refuse = false;
    chat.pump(resume: true);
    await until(() => chat.box.items.isEmpty);
    expect(phase(), AskPhase.sending);
    expect(sent(), [_answer, _answer]);
  });

  test('断线、有提问在等或要换 Agent 时不能发', () async {
    await start(running: true, more: [batch('q')]);
    expect(chat.askBlock, AskBlock.question);
    await chat.sendAsk('m', _answer);
    expect(chat.box.items, isEmpty);

    await start();
    chat.switchAgent(computers.all.single.sessions!.single, runtime('other'), null, const SessionConfig());
    expect(chat.askBlock, AskBlock.handoff);
    chat.keepAgent();
    expect(chat.askBlock, isNull);
    desk.cut();
    await until(() => chat.askBlock == AskBlock.offline);
    await chat.sendAsk('m', _answer);
    expect(chat.box.items, isEmpty);
  });

  test('还在写的回复和只读的对话不能操作，没写完就中断的可以', () async {
    await start(running: true, more: [agent('w', _card)]);
    expect(phase('w'), AskPhase.writing);
    desk.emit(ended(2, 't', status: EndStatus.cancelled));
    await until(() => !chat.running);
    expect(phase('w'), AskPhase.open);
    expect(phase('没有这条'), AskPhase.view);
    final computer = computers.all.single;
    for (final change in [
      {'readOnly': true},
      {'parentSessionId': 'a'},
      {'topicOf': 'a'},
      {
        'delegatedFrom': {'sessionId': 'a', 'delegationId': 'd'},
      },
    ]) {
      desk.changeSessions([_session, session('mark')]);
      await until(() => computer.sessions!.length == 2);
      expect(phase('w'), AskPhase.open);
      desk.changeSessions([
        Session.fromJson({..._session.toJson(), ...change}),
      ]);
      await until(() => computer.sessions!.length == 1);
      expect(phase('w'), AskPhase.view, reason: '$change');
    }
    desk.changeSessions([]);
    await until(() => computer.sessions!.isEmpty);
    chat.open(opened: Session.fromJson({..._session.toJson(), 'archived': true}));
    expect(phase('w'), AskPhase.view);
  });

  test('没发送的选择和填写离开页面后还在', () async {
    await start();
    final ask = ReplyAsk.find(_card).single;
    chat.askDraft('m', 0, ask).put(0, '先改桌面');
    chat.close(page: true);
    chat.open();
    await until(() => chat.live);
    expect(chat.askDraft('m', 0, ask).value, ['先改桌面']);
  });

  test('从卡片发出的消息存进队列，重启后仍认得', () async {
    await start(running: true, steer: false);
    await chat.sendAsk('m', _answer);
    final again = (await Computers.load()).all.single.conversation('s');
    expect(again.box.items.single.card, 'm');
  });
}

final _session = session('s', title: '主对话');
