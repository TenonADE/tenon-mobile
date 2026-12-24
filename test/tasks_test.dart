import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/needs_you.dart';
import 'package:tenon_mobile/state/tasks.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';

/// 几个测试共用的时刻，当天 12:00。
final _now = DateTime(2026, 5, 6, 12);
int _at({int days = 0, int hours = 0, int minutes = 0}) =>
    _now.add(Duration(days: days, hours: hours, minutes: minutes)).millisecondsSinceEpoch;

Map<String, Object?> _pin(String scope, [int at = 1]) => {
  'pin': {'scope': scope, 'at': at},
};
Map<String, Object?> _group(String id, {String? name, int updatedAt = 1}) => {
  'group': {'id': id, 'name': name ?? id, 'updatedAt': updatedAt},
};
Map<String, Object?> _from(String sessionId, {String? peerId}) => {
  'delegatedFrom': {'sessionId': sessionId, 'delegationId': 'd-$sessionId', 'peerId': ?peerId},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesk desk;
  late FakeDesk other;
  late Computers computers;

  setUp(() async {
    useRealNetwork();
    desk = await FakeDesk.start();
    other = await FakeDesk.start(name: '客厅的 Mac');
    computers = await Computers.load();
  });
  tearDown(() async {
    computers.dispose();
    await desk.host.close();
    await other.host.close();
  });

  Future<void> connect([List<FakeDesk>? desks]) async {
    for (final each in desks ?? [desk]) {
      await computers.pair(each.host.link());
      await until(() => computers.all.last.sessions != null);
    }
    // 等插件和项目也读到。
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  Tasks tasks([DateTime? now]) => Tasks(computers.all, now: now ?? _now);
  List<String> ids(Iterable<Task>? tasks) => [...?tasks?.map((task) => task.session.id)];
  Iterable<T> sent<T extends Command>([FakeDesk? from]) => (from ?? desk).commands.whereType<T>();

  test('按文件夹：提醒中的先归走，再按三种置顶分到各处，后置顶的在前，旧数据的置顶在最后', () async {
    desk.sessions = [
      session('old', pinned: true),
      session('g1', more: _pin('global', 5)),
      session('g2', more: _pin('global', 9)),
      session('d', more: _pin('device')),
      session('p1', more: _pin('project')),
      session('plain', updatedAt: 2),
      session('newer', updatedAt: 3),
      session('later', more: {..._pin('global', 99), 'snoozedUntil': _at(hours: 2)}),
      session('sooner', more: {'snoozedUntil': _at(hours: 1)}),
      session('loose', projectId: 'tmp'),
    ];
    await connect();
    final all = tasks();
    expect(ids(all.pinned), ['g2', 'g1', 'old']);
    expect(ids(all.snoozed), ['sooner', 'later']);
    final (:pins, :groups, :folders) = all.on(computers.all.single);
    expect(ids(pins), ['d']);
    expect(groups, isEmpty);
    expect([for (final folder in folders) folder.project?.name], ['tenon', null]);
    expect(ids(folders.first.pins), ['p1']);
    expect(ids(folders.first.tasks), ['newer', 'plain']);
    expect(ids(folders.last.tasks), ['loose']);
  });

  test('同一仓库的 worktree 归到主工作树，只有同一文件夹里派出的挂在上级下面', () async {
    Project project(String id, {String? repository, bool worktree = false, Group? group}) => Project(
      id: id,
      deviceId: 'host',
      name: id,
      path: '/$id',
      group: group,
      repository: repository == null
          ? null
          : ProjectRepository(id: repository, root: '/$id', branch: 'b-$id', worktree: worktree),
    );
    desk
      ..projects = [
        project('tree', repository: 'r', worktree: true),
        project('main', repository: 'r'),
        project(
          'else',
          group: const Group(id: 'g', name: '工作'),
        ),
      ]
      ..sessions = [
        session('a', projectId: 'main'),
        session('same', projectId: 'tree', more: _from('a')),
        session('away', projectId: 'else', more: _from('a')),
        session('helper', projectId: 'main', parent: 'a'),
      ];
    await connect();
    final all = tasks();
    final (pins: _, :groups, :folders) = all.on(computers.all.single);
    expect(folders.single.project!.id, 'main');
    expect(folders.single.projects, hasLength(2));
    expect(ids(folders.single.tasks), ['a']);
    expect(ids(folders.single.tasks.single.children), unorderedEquals(['same', 'helper']));
    expect(folders.single.tasks.single.branch, 'b-main');
    expect(groups.keys, ['g']);
    expect(ids(groups['g']!.single.tasks), ['away']);
    expect(groups['g']!.single.tasks.single.dispatcher!.session.id, 'a');
  });

  test('活动视图按需要你、待查看、运行中、最近、更早归类，范围可以换', () async {
    desk.sessions = [
      for (final id in ['waiting', 'failed', 'done', 'running', 'morning', 'night', 'week']) session(id),
    ];
    await connect();
    // 第一次读到时已有的结果都算看过，之后变化的才是新的。
    desk
      ..push(activity('waiting', waiting: 1, updatedAt: _at()))
      ..push(activity('failed', status: ExecutionStatus.failed, updatedAt: _at()))
      ..push(activity('done', status: ExecutionStatus.completed, updatedAt: _at()))
      ..push(activity('running', status: ExecutionStatus.running, updatedAt: _at()))
      ..push(activity('morning', status: ExecutionStatus.cancelled, updatedAt: _at(hours: -4)))
      ..push(activity('night', status: ExecutionStatus.cancelled, updatedAt: _at(hours: -14)))
      ..push(activity('week', status: ExecutionStatus.cancelled, updatedAt: _at(days: -7)));
    await until(() => computers.all.single.activityOf('week')?.updatedAt == _at(days: -7));
    Map<TaskPlace, List<String>> places(RecentRange range) =>
        tasks().byActivity(range).map((place, tasks) => MapEntry(place, ids(tasks)));
    expect(places(RecentRange.today), {
      TaskPlace.needsYou: unorderedEquals(['waiting', 'failed']),
      TaskPlace.review: ['done'],
      TaskPlace.running: ['running'],
      TaskPlace.recent: ['morning'],
      TaskPlace.earlier: ['night', 'week'],
    });
    expect(places(RecentRange.hours12)[TaskPlace.recent], ['morning']);
    expect(places(RecentRange.hours24)[TaskPlace.recent], ['morning', 'night']);
    expect(needsYou(tasks()).map((entry) => (entry.session.id, entry.failed)), [('waiting', false), ('failed', true)]);

    computers.all.single
      ..leave('done')
      ..leave('failed');
    expect(places(RecentRange.today)[TaskPlace.review], isNull);
    expect(places(RecentRange.today)[TaskPlace.needsYou], ['waiting']);
  });

  test('子任务要用户处理时单独进需要你，父任务留在自己的分区，提醒中的提前回来', () async {
    desk
      ..sessions = [
        for (final id in ['root', 'boss', 'done', 'idle']) session(id, updatedAt: _at(days: -3)),
        session('helper', parent: 'root', updatedAt: _at(days: -3)),
        session('kid', updatedAt: _at(days: -3), more: _from('boss')),
        session('broken', updatedAt: _at(days: -3), more: _from('done')),
        session('top', more: _pin('global')),
        session('below', parent: 'top'),
        session('asleep', more: {'snoozedUntil': _at(hours: 5)}),
        session('asked', parent: 'asleep'),
        session('asleep2', more: {'snoozedUntil': _at(hours: 5)}),
        session('failed', more: _from('asleep2')),
        session('quiet', more: {'snoozedUntil': _at(hours: 5)}),
      ]
      ..activities = [
        for (final id in ['helper', 'kid', 'below', 'asked']) activity(id, waiting: 1),
      ];
    await connect();
    desk
      ..push(activity('broken', status: ExecutionStatus.failed, updatedAt: _at(days: -2)))
      ..push(activity('failed', status: ExecutionStatus.failed, updatedAt: _at()));
    await until(() => computers.all.single.activityOf('failed')?.status == ExecutionStatus.failed);
    final all = tasks();
    final places = all.byActivity(RecentRange.today);
    expect(places[TaskPlace.needsYou], isNull);
    // 子任务在等也算还在进行，出错的不算。
    expect(ids(places[TaskPlace.running]), unorderedEquals(['root', 'boss', 'asleep']));
    expect(ids(places[TaskPlace.recent]), ['asleep2']);
    expect(ids(places[TaskPlace.earlier]), unorderedEquals(['done', 'idle']));
    expect(ids(all.pinned), ['top']);
    expect(all.pinned.single.needsUser, isFalse);
    expect(ids(all.snoozed), ['quiet']);
    expect(
      needsYou(all).map((entry) => entry.session.id),
      unorderedEquals(['helper', 'kid', 'below', 'asked', 'broken', 'failed']),
    );
  });

  test('看过的出错对话还有子任务在跑时归运行中，不管隔了几层', () async {
    desk
      ..sessions = [
        for (final id in ['a', 'b', 'c']) session(id, updatedAt: _at(days: -3)),
        session('a1', parent: 'a', updatedAt: _at(days: -3)),
        session('b1', updatedAt: _at(days: -3), more: _from('b')),
        session('b2', updatedAt: _at(days: -3), more: _from('b1')),
        session('c1', updatedAt: _at(days: -3), more: _from('c')),
      ]
      ..activities = [
        for (final id in ['a', 'b', 'b1', 'c']) activity(id, status: ExecutionStatus.failed),
        for (final id in ['a1', 'b2']) activity(id, status: ExecutionStatus.running),
        activity('c1', status: ExecutionStatus.completed),
      ];
    await connect();
    final places = tasks().byActivity(RecentRange.today);
    expect(ids(places[TaskPlace.running]), unorderedEquals(['a', 'b']));
    expect(ids(places[TaskPlace.earlier]), ['c']);
    // 行尾仍标出错。
    expect(places[TaskPlace.running]!.map((task) => task.status), everyElement(TaskStatus.failed));
  });

  test('看过的结果写到磁盘，重启后不会又成未读', () async {
    desk.sessions = [session('a')];
    await connect();
    desk.push(activity('a', status: ExecutionStatus.completed, updatedAt: 5));
    await until(() => computers.all.single.unseen('a'));
    computers.all.single.leave('a');
    computers.dispose();
    computers = await Computers.load();
    await until(() => computers.all.single.sessions != null);
    expect(computers.all.single.unseen('a'), isFalse);
    desk.push(activity('a', status: ExecutionStatus.completed, updatedAt: 6));
    await until(() => computers.all.single.unseen('a'));
  });

  test('提醒到期后回到原处并进待查看，要用户处理的提前回来', () async {
    desk
      ..sessions = [
        session('a', more: {..._pin('global'), 'snoozedUntil': _at(minutes: 10)}),
        session('b', more: {'snoozedUntil': _at(minutes: 20)}),
        session('busy', more: {'snoozedUntil': _at(hours: 5)}),
      ]
      ..activities = [activity('busy', waiting: 1)];
    await connect();
    expect(ids(tasks().snoozed), ['a', 'b']);
    expect(ids(tasks().byActivity(RecentRange.today)[TaskPlace.needsYou]), ['busy']);
    expect(tasks().nextReminder, _now.add(const Duration(minutes: 10)));

    final later = tasks(_now.add(const Duration(minutes: 10)));
    expect(ids(later.snoozed), ['b']);
    expect(ids(later.pinned), ['a']);
    expect(later.pinned.single.status, TaskStatus.unread);
    expect(tasks(_now.add(const Duration(hours: 1))).nextReminder, isNull);
    expect(ids(tasks(_now.add(const Duration(hours: 1))).byActivity(RecentRange.today)[TaskPlace.review]), ['b']);
  });

  test('看过到期的对话并离开后清除提醒，没到期的留着', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    desk.sessions = [
      session('due', more: {'snoozedUntil': now - 1000}),
      session('later', more: {'snoozedUntil': now + 3600000}),
    ];
    await connect();
    computers.all.single
      ..leave('later')
      ..leave('due');
    await until(() => sent<UpdateSession>().isNotEmpty);
    expect(sent<UpdateSession>().single.toJson(), {'type': 'UpdateSession', 'sessionId': 'due', 'snoozedUntil': null});
  });

  test('活动视图里分组整组放到最靠前的分区，要用户处理的单独列出', () async {
    desk
      ..sessions = [
        for (final id in ['run', 'old', 'ask']) session(id, updatedAt: _at(days: -3), more: _group('g')),
      ]
      ..activities = [activity('run', status: ExecutionStatus.running), activity('ask', waiting: 1)];
    await connect();
    final places = tasks().byActivity(RecentRange.today);
    expect(ids(places[TaskPlace.needsYou]), ['ask']);
    expect(ids(places[TaskPlace.running]), unorderedEquals(['run', 'old']));
    expect(places[TaskPlace.earlier], isNull);
    expect(Tasks.blocks(places[TaskPlace.running]!).single.groupId, 'g');
  });

  test('跨电脑分组名字不同时取最后改的，改正其余电脑，改名和解散发给每一台', () async {
    desk.sessions = [session('a', more: _group('g', name: '旧名', updatedAt: 1))];
    other.sessions = [session('b', more: _group('g', name: '新名', updatedAt: 2))];
    await connect([desk, other]);
    expect(tasks().groups['g']!.name, '新名');
    expect(ids(tasks().members('g')), ['a', 'b']);
    await until(() => sent<UpdateGroup>().isNotEmpty);
    expect(sent<UpdateGroup>().single.toJson(), {
      'type': 'UpdateGroup',
      'list': 'sessions',
      'groupId': 'g',
      'name': '新名',
    });
    expect(sent<UpdateGroup>(other), isEmpty);

    await computers.updateGroup('g', null);
    for (final desk in [desk, other]) {
      expect(sent<UpdateGroup>(desk).last.toJson()['name'], isNull);
    }
  });

  test('总管和它的话题不进项目，派出的显示在自己的项目里，不能分组', () async {
    desk
      ..coordinator = 'lead'
      ..sessions = [
        session(
          'agent',
          projectId: 'tmp',
          more: {
            'plugins': [
              {'pluginId': 'lead'},
            ],
          },
        ),
        session('topic', projectId: 'tmp', more: {'topicOf': 'agent'}),
        session('job', more: _from('agent')),
        session('remote', more: _from('gone', peerId: 'peer')),
        // 解绑后还带着话题的仍算。
        session('former', projectId: 'tmp'),
        session('kept', projectId: 'tmp', more: {'topicOf': 'former'}),
      ];
    await connect();
    desk.push(activity('job', status: ExecutionStatus.failed, updatedAt: _at()));
    await until(() => computers.all.single.activityOf('job')?.status == ExecutionStatus.failed);
    final all = tasks();
    expect(ids(all.agents), unorderedEquals(['agent', 'former']));
    expect(ids(all.agents.firstWhere((task) => task.session.id == 'agent').children), ['topic']);
    final (pins: _, groups: _, :folders) = all.on(computers.all.single);
    expect(ids(folders.single.tasks), unorderedEquals(['job', 'remote']));
    expect(folders.single.tasks.map((task) => task.groupable), everyElement(isFalse));
    // 总管派出的出错由总管处理。
    expect(needsYou(all), isEmpty);
  });

  test('显示设置写到磁盘，默认按文件夹和今天', () async {
    expect((computers.view.activity, computers.view.range), (false, RecentRange.today));
    computers.view
      ..activity = true
      ..range = RecentRange.hours48
      ..toggle('x');
    computers.dispose();
    computers = await Computers.load();
    expect((computers.view.activity, computers.view.range), (true, RecentRange.hours48));
    expect(computers.view.folded('x'), isTrue);
  });
}
