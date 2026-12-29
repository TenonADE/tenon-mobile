import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

/// 从回复分叉，以及在主对话里开话题。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final main = domo('s', title: '工作管家');
  final topic = session('new', more: {'topicOf': 's'});
  const at = ForkPoint(kind: .item, id: 'reply');
  late FakeDesk desk;

  setUp(() async {
    useRealNetwork();
    desk = await FakeDesk.start();
    desk
      ..coordinator = 'lead'
      ..runtimes = [runtime('r'), runtime('codex', planMode: true)]
      ..sessions = [main];
  });

  for (final command in const [ForkSession(sessionId: 's', at: at), OpenTopic(sessionId: 's', at: at)]) {
    test('${command.runtimeType} 连点和断线核对只用一个请求 ID', () async {
      final computers = await pairAll([desk]);
      final computer = computers.all.single;
      final ids = <String>[];
      desk.answer = (request) {
        if (request.command is! ForkSession && request.command is! OpenTopic) return null;
        ids.add(request.requestId);
        if (ids.length > 1) return Response(requestId: request.requestId, result: topic);
        Future.microtask(desk.host.sockets.last.close);
        return const Pong();
      };
      final (first, second) = (computer.branch('s', command), computer.branch('s', command));
      expect(await second, isNull);
      expect((await first)!.id, 'new');
      expect(ids, hasLength(2));
      expect(ids.toSet(), hasLength(1));
      expect(computer.branching('s'), isFalse);
    });
  }

  test('开话题失败时留着草稿，重试沿用主对话的权限和仅计划，只在话题里发出第一句', () async {
    desk.sessions = [
      Session.fromJson({
        ...main.toJson(),
        'config': {'permissionMode': 'full-access', 'planMode': true},
      }),
    ];
    var fail = true;
    desk.answer = (request) => switch (request.command) {
      OpenTopic() when fail => Error(
        requestId: request.requestId,
        error: const CommandError(code: 'Failed', message: '暂时无法创建'),
      ),
      OpenTopic() => Response(requestId: request.requestId, result: topic),
      SendTurn() => Response(requestId: request.requestId, result: turn('first', ExecutionStatus.running)),
      _ => null,
    };
    final Computers computers = await pairAll([desk]);
    final computer = computers.all.single;
    computer.newTask.text.text = '普通对话草稿';
    final task = computer.newTopic(desk.sessions.single);
    await task.load();
    task
      ..pickRuntime('codex')
      ..text.text = '先聊计划';
    expect(await task.start(), isNull);
    expect(task.text.text, '先聊计划');
    fail = false;
    await task.start();
    await until(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    final opened = desk.commands.whereType<OpenTopic>().last;
    expect((opened.sessionId, opened.runtimeId, opened.at, opened.continueFrom), ('s', 'codex', null, null));
    expect((opened.config!.permissionMode, opened.config!.planMode), (PermissionMode.fullAccess, true));
    final turnSent = desk.commands.whereType<SendTurn>().single;
    expect((turnSent.sessionId, turnSent.text), ('new', '先聊计划'));
    expect(desk.commands.whereType<CreateSession>(), isEmpty);
    expect(computer.newTask.text.text, '普通对话草稿');
    expect(task.text.text, isEmpty);
  });
}
