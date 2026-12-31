import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/computer.dart';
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
Project _project(String id, {String? name, String? group, String? groupName, int updatedAt = 1}) => Project(
  id: id,
  deviceId: 'host',
  name: name ?? id,
  path: '/$id',
  group: group == null ? null : SavedGroup(id: group, name: groupName ?? group, updatedAt: updatedAt),
);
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

  /// 断线并过完 5 秒缓冲，[buffering] 在缓冲期内调用。
  void lose(Computer computer, [void Function()? buffering]) {
    computer.client.close();
    fakeAsync((clock) {
      computer.client.onStatus(ConnectionStatus.reconnecting, null);
      buffering?.call();
      clock.elapse(const Duration(seconds: 5));
    });
  }

  Future<void> connect([List<FakeDesk>? desks]) async {
    for (final each in desks ?? [desk]) {
      await computers.pair(each.host.link());
      await until(() => computers.all.last.sessions != null);
    }
    // 等插件和项目也读到。
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  void see(String id) => computers.all.single.markSeen(computers.all.single.activityOf(id));
  Tasks tasks([DateTime? now]) => Tasks(computers.all, now: now ?? _now);
  List<String> ids(Iterable<Task>? tasks) => [...?tasks?.map((task) => task.session.id)];
  Iterable<T> sent<T extends Command>([FakeDesk? from]) => (from ?? desk).commands.whereType<T>();

  test('按项目：提醒中的先归走，再按三种置顶分到各处，后置顶的在前，旧数据的置顶在最后', () async {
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

  test('新建目录只接受单个名称，长度按协议码点计算', () {
    for (final name in ['', '.', '..', '../app', r'a\b', 'a' * 256]) {
      expect(Computer.validFolderName(name), isFalse);
    }
    expect(Computer.validFolderName('a' * 254 + '🌲'), isTrue);
  });

  test('首次添加时用一个请求保存头像和名称，重复添加不改已有项目', () async {
    await connect();
    const project = Project(
      id: 'new',
      deviceId: 'host',
      name: 'App',
      path: '/app',
      avatarSource: 'initials',
      avatarShape: ProjectAvatarShape.octagon,
    );
    desk.answer = (r) => r.command is AddProject ? Response(requestId: r.requestId, result: project) : null;
    final computer = computers.all.single;
    const settings = ProjectSettings(
      name: Nullable('App'),
      avatarSource: 'initials',
      avatarShape: ProjectAvatarShape.octagon,
    );
    expect((await computer.addProject('/app', settings: settings)).name, 'App');
    expect(sent<AddProject>().single.settings?.toJson(), settings.toJson());
    await computer.addProject('/app');
    final saved = computer.projects.where((p) => p.path == '/app').single;
    expect(saved.avatarSource, 'initials');
    expect(saved.avatarShape, ProjectAvatarShape.octagon);
    expect(sent<UpdateProject>(), isEmpty);
  });

  test('同一仓库的子目录独立展示，其他工作树对应的相对目录仍然合并', () async {
    Project app(String root, String sub) => Project(
      id: '$root$sub',
      name: sub,
      path: '/$root$sub',
      avatarShape: root == 'main' ? ProjectAvatarShape.circle : ProjectAvatarShape.octagon,
      deviceId: 'host',
      repository: ProjectRepository(id: 'repo', root: '/$root', worktree: root != 'main'),
    );
    desk
      ..projects = [app('feat', '/apps/web'), app('main', '/apps/web'), app('main', '/apps/admin'), app('main', '')]
      ..sessions = [session('web', projectId: 'feat/apps/web')];
    await connect();
    final all = tasks();
    final computer = computers.all.single;
    final task = all.find('web')!;
    expect(task.folder.project!.id, 'main/apps/web');
    expect(task.folder.project!.avatarShape, ProjectAvatarShape.circle);
    expect(task.project!.avatarShape, ProjectAvatarShape.octagon);
    expect(all.folderOf(computer, 'main/apps/admin').projects.single.id, 'main/apps/admin');
    expect(all.folderOf(computer, 'main').projects.single.id, 'main');
  });

  test('同一仓库的 worktree 归到主工作树，只有同一文件夹里派出的挂在上级下面', () async {
    Project project(String id, {String? repository, bool worktree = false, SavedGroup? group}) => Project(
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
          group: const SavedGroup(id: 'g', name: '工作', updatedAt: 1),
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
    expect((groups.single.id, groups.single.name), ('g', '工作'));
    expect(ids(groups.single.folders.single.tasks), ['away']);
    expect(groups.single.folders.single.tasks.single.dispatcher!.session.id, 'a');
  });

  test('状态视图按需要你、待查看、运行中、最近、更早归类，范围可以换', () async {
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
    expect(needsYou(tasks()).map((entry) => (entry.task.session.id, entry.failed)), [
      ('waiting', false),
      ('failed', true),
    ]);

    see('done');
    see('failed');
    expect(places(RecentRange.today)[TaskPlace.review], isNull);
    expect(places(RecentRange.today)[TaskPlace.needsYou], ['waiting']);
  });

  test('原生待办归所属对话，委派单独列出，稍后提醒的提前回来', () async {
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
    expect(ids(places[TaskPlace.needsYou]), unorderedEquals(['root', 'asleep']));
    expect(ids(places[TaskPlace.running]), ['boss']);
    expect(ids(places[TaskPlace.recent]), ['asleep2']);
    expect(ids(places[TaskPlace.earlier]), unorderedEquals(['done', 'idle']));
    expect(ids(all.pinned), ['top']);
    expect(all.pinned.single.needsUser, isTrue);
    expect(ids(all.snoozed), ['quiet']);
    expect(
      needsYou(all).map((entry) => entry.task.session.id),
      unorderedEquals(['root', 'kid', 'top', 'asleep', 'broken', 'failed']),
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
    see('a');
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

  test('状态视图里同组的对话各自归类', () async {
    desk
      ..sessions = [
        for (final id in ['run', 'old', 'ask']) session(id, updatedAt: _at(days: -3), more: _group('g')),
      ]
      ..activities = [activity('run', status: ExecutionStatus.running), activity('ask', waiting: 1)];
    await connect();
    expect(tasks().byActivity(RecentRange.today).map((place, tasks) => MapEntry(place, ids(tasks))), {
      TaskPlace.needsYou: ['ask'],
      TaskPlace.running: ['run'],
      TaskPlace.earlier: ['old'],
    });
  });

  test('被中断的对话不等它派到别处的任务，没中断的算有后台工作', () async {
    desk
      ..projects = [_project('p'), _project('q')]
      ..sessions = [
        for (final id in ['stopped', 'done']) session(id, updatedAt: _at(hours: -1)),
        session('a', projectId: 'q', more: _from('stopped')),
        session('b', projectId: 'q', more: _from('done')),
      ]
      ..activities = [
        activity('stopped', status: ExecutionStatus.cancelled),
        activity('done', status: ExecutionStatus.completed),
        for (final id in ['a', 'b']) activity(id, status: ExecutionStatus.running),
      ];
    await connect();
    final places = tasks().byActivity(RecentRange.today);
    expect(ids(places[TaskPlace.running]), unorderedEquals(['a', 'b', 'done']));
    expect(ids(places[TaskPlace.recent]), ['stopped']);
    expect(places[TaskPlace.recent]!.single.status, TaskStatus.idle);
  });

  test('收起时只标没看过的出错，提醒到期的出错对话显示未读', () async {
    desk
      ..sessions = [
        session('a'),
        session('due', more: {'snoozedUntil': _at(minutes: -1)}),
      ]
      ..activities = [
        for (final id in ['a', 'due']) activity(id, status: ExecutionStatus.failed, updatedAt: _at(hours: -1)),
      ];
    await connect();
    Task find(String id) => tasks().all.firstWhere((task) => task.session.id == id);
    expect(find('a').status, TaskStatus.failed);
    expect(Tasks.mostUrgent([find('a')]), TaskStatus.idle);
    expect(find('due').status, TaskStatus.unread);
    expect(Tasks.mostUrgent([find('a'), find('due')]), TaskStatus.unread);

    desk.push(activity('a', status: ExecutionStatus.failed, updatedAt: _at()));
    await until(() => computers.all.single.unseen('a'));
    expect(Tasks.mostUrgent([find('a')]), TaskStatus.failed);
  });

  test('项目分组的成员在不同电脑时放在各台电脑上面，不在电脑下重复，同一台的留在那台', () async {
    desk.projects = [_project('p', group: 'both'), _project('q', group: 'own'), _project('r')];
    other.projects = [_project('s', group: 'both')];
    await connect([desk, other]);
    final all = tasks();
    List<String> names(Iterable<Folder> folders) => [for (final folder in folders) folder.project!.id];
    expect(all.spread.map((group) => (group.id, names(group.folders).join())), [('both', 'ps')]);
    final first = all.on(computers.all.first);
    expect(first.groups.map((group) => (group.id, names(group.folders).join())), [('own', 'q')]);
    expect(names(first.folders), ['r']);
    final last = all.on(computers.all.last);
    expect(last.groups, isEmpty);
    expect(last.folders, isEmpty);
  });

  test('对话分组放在能装下全部成员的一层，暂时装不下时各项目列出自己的', () async {
    desk
      ..projects = [_project('p', group: 'w'), _project('q', group: 'w'), _project('r')]
      ..sessions = [
        session('p1', updatedAt: 9, more: _group('same')),
        session('p2', updatedAt: 8, more: _group('same')),
        session('p3', updatedAt: 7, more: _group('cross')),
        session('q1', projectId: 'q', updatedAt: 6, more: _group('cross')),
        session('p4', updatedAt: 5, more: _group('split')),
        session('r1', projectId: 'r', updatedAt: 4, more: _group('split')),
        // 别的成员置顶到了别处，分组仍在能装下它们的一层。
        session('p5', updatedAt: 3, more: {..._group('pinned'), ..._pin('global')}),
        session('q2', projectId: 'q', updatedAt: 2, more: _group('pinned')),
      ];
    await connect();
    final all = tasks();
    final (pins: _, :groups, :folders) = all.on(computers.all.single);
    List<(String, String)> listed(Iterable<ChatGroup> chats) => [
      for (final chat in chats) (chat.id, ids(chat.tasks).join(' ')),
    ];
    expect(listed(groups.single.chats), [('cross', 'p3 q1'), ('pinned', 'q2')]);
    final [p, q] = groups.single.folders;
    expect(listed(p.chats), [('same', 'p1 p2'), ('split', 'p4')]);
    expect(p.tasks, isEmpty);
    expect(q.all, isEmpty);
    expect(q.moved, isTrue);
    expect(listed(folders.single.chats), [('split', 'r1')]);

    // 连上另一台后才知道还有成员在那里的项目，分组移到项目分组下面。
    other
      ..projects = [_project('o', group: 'w')]
      ..sessions = [session('o1', projectId: 'o', more: _group('same'))];
    await connect([other]);
    expect(listed(tasks().spread.single.chats).map((chat) => chat.$1), unorderedEquals(['same', 'cross', 'pinned']));
  });

  test('只能加入同一个项目或同一个项目分组里的对话分组；离开项目分组时算出要退出的对话', () async {
    desk
      ..projects = [_project('p', group: 'w'), _project('q', group: 'w'), _project('r'), _project('s', group: 'v')]
      ..sessions = [
        session('p1', more: _group('same')),
        session('p2', more: _group('cross')),
        session('q1', projectId: 'q', more: _group('cross')),
        session('r1', projectId: 'r', more: _group('alone')),
        // 本来就不在一起的，和项目分组无关。
        session('p3', more: _group('split')),
        session('r2', projectId: 'r', more: _group('split')),
      ];
    await connect();
    final all = tasks();
    Folder folder(String id) => all.folderOf(computers.all.single, id);
    List<String> open(String project, {Task? moving}) => [
      for (final id in all.chats.keys)
        if (all.accepts(id, folder(project), moving: moving)) id,
    ];
    expect(open('p'), unorderedEquals(['same', 'cross']));
    expect(open('q'), unorderedEquals(['same', 'cross']));
    expect(open('r'), ['alone']);
    expect(open('s'), isEmpty);
    // 组里只有它自己时，它现在在哪里不影响。
    expect(open('s', moving: all.chats['alone']!.tasks.single), ['alone']);

    expect(ids(all.leaving([folder('p')])), ['p2']);
    expect(ids(all.leaving([folder('p'), folder('q')])), unorderedEquals(['p2', 'q1']));
    expect(all.leaving([folder('r')]), isEmpty);
  });

  test('只显示一台时，派出和分组仍按全部电脑算，只列出那一台上的', () async {
    desk
      ..coordinator = 'lead'
      ..projects = [_project('app', group: 'w'), _project('tmp')]
      ..sessions = [domo('agent', title: '管家'), session('a', projectId: 'app', more: _group('g'))];
    other
      ..projects = [_project('server', group: 'w'), _project('solo', group: 'only')]
      ..sessions = [
        session('b', projectId: 'server', more: _group('g')),
        session('sent', projectId: 'server', more: _from('agent')),
      ];
    await connect([desk, other]);
    final [first, second] = computers.all;
    computers.view.computer = first.host.id;
    final all = computers.tasks();
    expect(ids(all.listed), unorderedEquals(['agent', 'a']));
    expect(all.spread, isEmpty);
    final group = all.on(first).groups.single;
    expect([for (final folder in group.folders) folder.project!.id], ['app']);
    expect(ids(group.all), ['a']);
    // 解散时另一台上的成员也要退出。
    expect(ids(all.leaving(all.foldersIn('w'))), unorderedEquals(['a', 'b']));
    expect(all.projectGroups.keys, containsAll(['w', 'only']));

    computers.view.computer = second.host.id;
    final rest = computers.tasks();
    expect(rest.agents, isEmpty);
    // 派出它的 Domo 没显示，也不当成自己开的对话。
    expect(ids(rest.others), ['b']);
    expect(rest.needsOn(first), 0);
    desk.push(activity('agent', waiting: 1));
    await until(() => computers.tasks().needsOn(first) == 1);
    expect(needsYou(computers.tasks()), isEmpty);
  });

  test('跨电脑分组名字不同时取最后改的，改正其余电脑，改名和解散发给每一台', () async {
    desk
      ..projects = [_project('p', group: 'w', groupName: '新项目组', updatedAt: 2)]
      ..sessions = [session('a', more: _group('g', name: '旧名', updatedAt: 1))];
    other
      ..projects = [_project('q', group: 'w', groupName: '旧项目组', updatedAt: 1)]
      ..sessions = [
        session(
          'b',
          projectId: 'q',
          more: _group('g', name: '新名', updatedAt: 2),
        ),
      ];
    await connect([desk, other]);
    expect(tasks().chats['g']!.name, '新名');
    expect(ids(tasks().chats['g']!.tasks), ['a', 'b']);
    expect(tasks().spread.single.name, '新项目组');
    await until(() => sent<UpdateGroup>().isNotEmpty && sent<UpdateGroup>(other).isNotEmpty);
    expect(
      sent<UpdateGroup>().map((command) => command.toJson()),
      everyElement({'type': 'UpdateGroup', 'list': 'sessions', 'groupId': 'g', 'name': '新名'}),
    );
    expect(
      sent<UpdateGroup>(other).map((command) => command.toJson()),
      everyElement({'type': 'UpdateGroup', 'list': 'projects', 'groupId': 'w', 'name': '新项目组'}),
    );

    for (final (list, id) in [(UpdateGroupList.sessions, 'g'), (UpdateGroupList.projects, 'w')]) {
      await computers.updateGroup(list, id, null);
      for (final desk in [desk, other]) {
        expect(sent<UpdateGroup>(desk).last.toJson(), {
          'type': 'UpdateGroup',
          'list': list.value,
          'groupId': id,
          'name': null,
        });
      }
    }
  });

  test('Domo 跨电脑按主对话最近的用户发言排列，话题和回复不改变顺序', () async {
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('busy'),
        session('topic', updatedAt: 90, more: {'topicOf': 'busy'}),
        domo('empty'),
      ]
      ..activities = [const ActivitySummary(sessionId: 'busy', waitingCount: 0, updatedAt: 80, lastUserMessageAt: 20)];
    other
      ..coordinator = 'lead'
      ..sessions = [domo('recent')]
      ..activities = [const ActivitySummary(sessionId: 'recent', waitingCount: 0, lastUserMessageAt: 30)];
    await connect([desk, other]);
    expect(ids(tasks().agents), ['recent', 'busy', 'empty']);
    desk.push(const ActivitySummary(sessionId: 'busy', waitingCount: 0, updatedAt: 80, lastUserMessageAt: 40));
    await until(() => computers.all.first.activityOf('busy')?.lastUserMessageAt == 40);
    expect(ids(tasks().agents), ['busy', 'recent', 'empty']);
  });

  test('Domo 和它的话题不进项目，也不能分组；派出的不在两种视图里，只列在 Domo 自己那里，置顶后才出现', () async {
    desk
      ..projects = [...desk.projects, _project('q')]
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
        session('job', updatedAt: 9, more: _from('agent')),
        // 隔着一层和从话题里派出的也算。
        session('step', projectId: 'q', updatedAt: 8, more: _from('job')),
        session('side', projectId: 'tmp', updatedAt: 7, more: _from('topic')),
        session('kept-up', updatedAt: 6, more: {..._from('agent'), ..._pin('project')}),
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
    expect(ids(all.find('agent')!.sent), ['job', 'step', 'side', 'kept-up']);
    expect(folders.map((folder) => folder.project?.id), ['p', 'q']);
    expect(ids(folders.expand((folder) => folder.all)), ['kept-up', 'remote']);
    expect(
      ids(all.byActivity(RecentRange.today).values.expand((tasks) => tasks)),
      unorderedEquals(['kept-up', 'remote']),
    );
    expect([
      for (final task in all.all)
        if (task.groupable) task.session.id,
    ], unorderedEquals(['job', 'step', 'side', 'kept-up', 'remote']));
    // 派出的出错仍要用户看到。
    expect(needsYou(all).map((entry) => (entry.task.session.id, entry.failed)), [('job', true)]);
  });

  test('Domo 派出的对话在同一项目里又派出的也列在 Domo 那里，不挂在上一层下面', () async {
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent'),
        session('a', updatedAt: 9, more: _from('agent')),
        session('b', updatedAt: 8, more: _from('a')),
        session('c', updatedAt: 7, more: _from('b')),
        // 和 Domo 无关的照旧挂在上一层下面。
        session('mine', updatedAt: 6),
        session('below', updatedAt: 5, more: _from('mine')),
      ];
    await connect();
    final all = tasks();
    expect(ids(all.find('agent')!.sent), ['a', 'b', 'c']);
    expect(all.find('a')!.children, isEmpty);
    expect(ids(all.others), ['mine']);
    expect(ids(all.find('mine')!.children), ['below']);
  });

  test('Domo 自己要处理的只算在它自己上，不进“需要你”；话题、子 Agent 和派出的照常算', () async {
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent'),
        session('topic', projectId: 'tmp', more: {'topicOf': 'agent'}),
        session('helper', parent: 'agent'),
        session('job', more: _from('agent')),
      ]
      ..activities = [
        activity('agent', waiting: 2),
        for (final id in ['topic', 'helper', 'job']) activity(id, waiting: 1),
      ];
    await connect();
    final all = tasks();
    expect(all.agents.single.needsUser, isTrue);
    expect(needsYou(all).map((entry) => entry.task.session.id), unorderedEquals(['topic', 'agent', 'job']));
  });

  test('回复结束后后台命令还在跑的归运行中，和正在回复的状态不同；断线后都变成不知道', () async {
    desk
      ..sessions = [
        session('run'),
        session('bg', more: {'background': true}),
        // 中断后命令没停也算。
        session('cut', more: {'background': true}),
      ]
      ..activities = [
        activity('run', status: ExecutionStatus.running),
        activity('bg', status: ExecutionStatus.completed),
        activity('cut', status: ExecutionStatus.cancelled),
      ];
    await connect();
    Map<String, TaskStatus> all() => {for (final task in tasks().all) task.session.id: task.status};
    expect(all(), {'run': TaskStatus.running, 'bg': TaskStatus.background, 'cut': TaskStatus.background});
    expect(ids(tasks().byActivity(RecentRange.today)[TaskPlace.running]), hasLength(3));

    lose(computers.all.single, () => expect(all()['run'], TaskStatus.running));
    expect(all().values, everyElement(TaskStatus.stale));
    expect(tasks().byActivity(RecentRange.today)[TaskPlace.running], isNull);
  });

  test('重连后读到新列表前仍是上次的状态，不先当成在跑', () async {
    desk
      ..sessions = [session('run')]
      ..activities = [activity('run', status: ExecutionStatus.running)];
    await connect();
    TaskStatus status() => tasks().find('run')!.status;
    expect(status(), TaskStatus.running);

    lose(computers.all.single);
    // 扣住列表的响应。
    Request? held;
    desk.answer = (request) {
      if (request.command is! ListSessions) return null;
      held = request;
      return const Pong();
    };
    computers.all.single.client.start();
    await until(() => held != null && computers.all.single.status == ConnectionStatus.open);
    expect(status(), TaskStatus.stale);
    expect(tasks().byActivity(RecentRange.today)[TaskPlace.running], isNull);

    desk.send(
      Response(
        requestId: held!.requestId,
        result: ListSessionsResult(
          sessions: desk.sessions,
          activities: [activity('run', status: ExecutionStatus.running)],
        ),
      ),
    );
    await until(() => status() == TaskStatus.running);
    expect(ids(tasks().byActivity(RecentRange.today)[TaskPlace.running]), ['run']);
  });

  test('只等着断线电脑上的任务时不知道现在怎样，也不算运行中', () async {
    final other = await FakeDesk.start(name: '客厅的 Mac');
    addTearDown(other.host.close);
    desk
      ..sessions = [session('a')]
      ..activities = [activity('a', status: ExecutionStatus.completed)];
    other
      ..sessions = [session('b', more: _from('a', peerId: 'peer'))]
      ..activities = [activity('b', status: ExecutionStatus.running)];
    await connect();
    await computers.pair(other.host.link());
    await until(() => computers.all.last.sessions != null);
    expect(tasks().find('a')!.status, TaskStatus.background);

    lose(computers.all.last);
    expect(tasks().find('a')!.status, TaskStatus.stale);
    expect(tasks().byActivity(RecentRange.today)[TaskPlace.running], isNull);
  });

  test('显示设置写到磁盘，默认按项目和今天', () async {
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
