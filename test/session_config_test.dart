import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

const _picked = SessionConfig(
  modelId: 'deep',
  options: {'effort': 'high', 'fast': true},
  permissionMode: PermissionMode.auto,
  planMode: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesk desk;
  late Computers computers;
  late Conversation chat;

  Future<void> open({Map<String, Object?> more = const {}, bool running = false}) async {
    useRealNetwork();
    desk = await FakeDesk.start();
    desk
      ..settings = const PeerFeatures(inputSuggestions: true)
      ..runtimes = [runtime('r', harness: 'claude', steer: true, planMode: true)]
      ..sessions = [session('s', more: more)]
      ..entities['s'] = [turn('t', running ? ExecutionStatus.running : ExecutionStatus.completed)]
      ..items['s'] = [agent('a', '开始')];
    computers = await pairAll([desk]);
    chat = await openSession(computers, desk);
  }

  Iterable<SendTurn> sent() => desk.commands.whereType<SendTurn>();
  Map<String, Object?> remembered() {
    final computer = computers.all.single;
    return computer.choices.configOf(computer.runtimes.single).toJson();
  }

  void configure(SessionConfig config) => chat.configure(computers.all.single.sessions!.single, config);

  void accept() => desk.answer = (request) => request.command is SendTurn
      ? Response(requestId: request.requestId, result: turn('n', ExecutionStatus.completed))
      : null;

  void refuse() => desk.answer = (request) => request.command is SendTurn
      ? Error(
          requestId: request.requestId,
          error: const CommandError(code: 'SessionBusy', message: 'busy'),
        )
      : null;

  Future<void> send(String text) {
    chat.draft.text = text;
    return chat.send();
  }

  test('改的模型和权限随下一条消息生效，发出才记给新对话，之后不重复带', () async {
    await open();
    accept();
    final before = remembered();
    configure(_picked);
    expect(remembered(), before);
    await send('看看');
    expect(sent().single.config!.toJson(), _picked.toJson());
    expect(remembered(), _picked.toJson());
    desk.changeSessions([
      session('s', more: {'config': _picked.toJson()}),
    ]);
    await until(() => computers.all.single.sessions!.single.config.modelId == 'deep');
    await send('继续');
    expect(sent().last.config, isNull);
  });

  test('没发出去时改过的权限留着；话题里改的不影响新对话', () async {
    await open(more: {'topicOf': 'main'});
    refuse();
    final before = remembered();
    configure(_picked);
    await send('看看');
    expect(chat.failure, isNotNull);
    accept();
    await chat.send();
    expect([for (final turn in sent()) turn.config!.toJson()], [_picked.toJson(), _picked.toJson()]);
    expect(remembered(), before);
  });

  test('开自动批准马上生效，不发消息；没改成时保持原样', () async {
    await open();
    final computer = computers.all.single;
    var fail = true;
    desk.answer = (request) => switch (request.command) {
      SetUnattended() when fail => Error(
        requestId: request.requestId,
        error: const CommandError(code: 'Oops', message: '目录不见了'),
      ),
      SetUnattended(:final enabled) => Response(
        requestId: request.requestId,
        result: session('s', more: {'unattended': enabled}),
      ),
      _ => null,
    };
    await expectLater(computer.setUnattended('s', true), throwsException);
    expect(computer.sessions!.single.unattended, isNot(true));
    fail = false;
    await computer.setUnattended('s', true);
    expect(computer.sessions!.single.unattended, isTrue);
    expect(sent(), isEmpty);
  });

  test('一轮结束才有输入建议，写了草稿或换 Agent 时没有', () async {
    await open(running: true);
    expect(chat.suggestionTurnId, isNull);
    desk.emit(ended(2, 't'));
    await until(() => !chat.running);
    expect(chat.suggestionTurnId, 't');
    chat.draft.text = '我来写';
    expect(chat.suggestionTurnId, isNull);
    chat.draft.clear();
    chat.switchAgent(chat.session!, runtime('other'), null, chat.session!.config);
    expect(chat.suggestionTurnId, isNull);
    chat.keepAgent();
    expect(chat.suggestionTurnId, 't');
  });
}
