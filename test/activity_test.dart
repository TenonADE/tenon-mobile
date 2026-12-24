import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/needs_you.dart';
import 'package:tenon_mobile/state/tasks.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesk desk;
  late Computers computers;

  setUp(() async {
    useRealNetwork();
    desk = await FakeDesk.start();
    computers = await Computers.load();
  });
  tearDown(() async {
    computers.dispose();
    await desk.host.close();
  });

  Computer computer() => computers.all.single;
  ExecutionStatus? status(String id) => computer().activityOf(id)?.status;
  List<(String, String, int)> needs() => [
    for (final (computer: _, :session, :task, number: _, :count, failed: _, agent: _) in needsYou(Tasks(computers.all)))
      (session.id, task.id, count),
  ];

  Future<void> connect() async {
    await computers.pair(desk.host.link());
    await until(() => computer().sessions != null);
  }

  test('状态和时间来自列表里的摘要，之后随推送更新，不订阅会话', () async {
    desk
      ..sessions = [session('a', updatedAt: 1), session('b', updatedAt: 5)]
      ..activities = [activity('a', status: ExecutionStatus.running, updatedAt: 1), activity('b', updatedAt: 5)];
    await connect();
    expect(status('a'), ExecutionStatus.running);
    expect(computer().activityOf('b')!.status, isNull);

    desk.push(activity('a', status: ExecutionStatus.failed, waiting: 1, updatedAt: 9));
    await until(() => status('a') == ExecutionStatus.failed);
    expect(computer().waitingIn('a'), isTrue);
    expect(computer().activeAt(computer().sessions!.first), 9);
    expect(desk.commands.where((command) => command is Subscribe || command is GetSnapshot), isEmpty);
  });

  test('紧跟在列表后面的推送不会被列表里的旧值盖掉', () async {
    desk
      ..sessions = [session('a')]
      ..activities = [activity('a', status: ExecutionStatus.running)]
      ..afterList = () => desk.push(activity('a', status: ExecutionStatus.completed));
    await connect();
    await until(() => status('a') == ExecutionStatus.completed);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(status('a'), ExecutionStatus.completed);
  });

  test('子助手的等待数逐层算到上级，每条只计一次', () async {
    desk
      ..sessions = [
        session('main'),
        session('child', parent: 'main'),
        session('grandchild', parent: 'child'),
        session('other'),
      ]
      ..activities = [activity('main', waiting: 1), activity('grandchild', waiting: 2)];
    await connect();
    expect(['main', 'child', 'grandchild', 'other'].map(computer().waitingIn), [true, true, true, false]);
    expect(needs(), unorderedEquals([('main', 'main', 1), ('grandchild', 'main', 2)]));

    desk.push(activity('grandchild'));
    await until(() => !computer().waitingIn('child'));
    expect(needs(), [('main', 'main', 1)]);
  });

  test('归档后不再计入，不在列表里的会话的推送不起作用', () async {
    desk
      ..sessions = [session('a'), session('a-child', parent: 'a'), session('b')]
      ..activities = [activity('a', waiting: 1), activity('a-child', waiting: 1), activity('b', waiting: 1)];
    await connect();
    expect(needs(), hasLength(3));

    // 电脑的列表默认略去归档的任务和它的子助手。
    desk.changeSessions([session('b')]);
    await until(() => computer().sessions!.length == 1);
    expect(needs(), [('b', 'b', 1)]);

    desk
      ..push(activity('a', waiting: 4))
      ..push(activity('unknown', waiting: 4))
      ..push(activity('b', waiting: 2));
    await until(() => computer().activityOf('b')!.waitingCount == 2);
    expect(needs(), [('b', 'b', 2)]);
  });

  test('断线期间保留上次的状态，重连后随列表更新', () async {
    desk
      ..sessions = [session('a')]
      ..activities = [activity('a', status: ExecutionStatus.running, waiting: 1)];
    await connect();
    desk.activities = [activity('a', status: ExecutionStatus.completed)];
    await desk.host.sockets.last.close();
    await until(() => computer().status == ConnectionStatus.reconnecting);
    expect(status('a'), ExecutionStatus.running);
    expect(needs(), [('a', 'a', 1)]);

    await until(() => status('a') == ExecutionStatus.completed);
    expect(needs(), isEmpty);
  });

  test('重连后电脑换成旧版，不再显示之前的状态', () async {
    desk
      ..sessions = [session('a')]
      ..activities = [activity('a', status: ExecutionStatus.running, waiting: 1)];
    await connect();
    expect(computer().healthy, isTrue);
    desk.reportsActivity = false;
    await desk.host.sockets.last.close();
    await until(() => computer().status == ConnectionStatus.reconnecting);
    await until(() => computer().status == ConnectionStatus.open);
    expect(computer().healthy, isFalse);
    expect(computer().activityOf('a'), isNull);
    expect(needs(), isEmpty);
  });

  test('移除电脑后断开连接，不再重连，重新启动也没有了', () async {
    final other = await FakeDesk.start(name: '客厅的 Mac');
    addTearDown(other.host.close);
    desk
      ..sessions = [session('a')]
      ..activities = [activity('a', waiting: 1)];
    await connect();
    await computers.pair(other.host.link());
    await until(() => computers.all.last.status == ConnectionStatus.open);

    final handshakes = desk.host.handshakes;
    await computers.remove(computers.all.first);
    expect(computers.all.single.host.name, '客厅的 Mac');
    expect(needs(), isEmpty);
    await until(() => desk.host.sockets.last.closeCode != null);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(desk.host.handshakes, handshakes);

    computers.dispose();
    computers = await Computers.load();
    expect(computers.all.single.host.name, '客厅的 Mac');
  });
}
