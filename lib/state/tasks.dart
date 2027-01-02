import 'dart:math';

import 'package:tenon_protocol/tenon_protocol.dart';

import 'computer.dart';
import 'prompt_cache.dart';

/// 对话在行尾显示的状态，越靠前越要紧。[stale] 是断线前还在进行，重新读到列表前不知道现在怎样。
enum TaskStatus { waiting, failed, running, background, stale, unread, idle }

/// 状态视图的分区，每个对话归入第一个符合的。
enum TaskPlace { needsYou, review, running, recent, earlier }

/// “最近”分区的范围。
enum RecentRange {
  today,
  hours12,
  hours24,
  hours48;

  DateTime since(DateTime now) => switch (this) {
    today => DateTime(now.year, now.month, now.day),
    hours12 => now.subtract(const Duration(hours: 12)),
    hours24 => now.subtract(const Duration(hours: 24)),
    hours48 => now.subtract(const Duration(hours: 48)),
  };
}

/// 列表里的一个对话，状态按 [Tasks.now] 算。
class Task {
  Task._(this._tasks, this.computer, this.session, {required this.isAgent});

  final Tasks _tasks;
  final Computer computer;
  final Session session;

  /// 是 Domo。解绑后还带着话题的也算。
  final bool isAgent;

  /// 派出它的对话。不是派出的，或查不到派出方时为 null。
  Task? dispatcher;

  /// 它派出的对话，可能在其他项目或其他电脑上。
  final dispatched = <Task>[];

  /// Domo 派出的顶层对话，最近活动的在前，见 [behind]。
  final sent = <Task>[];

  /// 完整层级用于计算运行状态、待办、最近活动和归档范围。对话列表只展示独立对话。
  final children = <Task>[];
  late final visibleChildren = children.where((task) => !task.isSubagent).toList();

  /// 原生子 Agent 所属的任务，其他对话是它自己。
  late final Task root = isSubagent ? (_tasks._byId[session.parentSessionId]?.root ?? this) : this;

  /// 所属任务有多个子 Agent 时的编号，按开始的先后从 1 编。
  int? number;

  bool get isSubagent => session.kind == SessionKind.subagent;
  bool get isTopic => session.topicOf != null;

  /// 话题所属的 Domo。
  Task? get main => _tasks._byId[session.topicOf];

  /// 派出它的 Domo，隔着几层、从话题里派出的也算。Domo 自己的话题和子 Agent 不算派出。
  late final Task? behind = () {
    var sent = false;
    for (var task = this; ;) {
      final Session(:parentSessionId, :delegatedFrom, :topicOf) = task.session;
      sent = sent || parentSessionId == null && delegatedFrom != null;
      final from = _tasks._byId[parentSessionId ?? delegatedFrom?.sessionId ?? topicOf];
      if (from == null) return null;
      if (from.isAgent) return sent ? from : null;
      task = from;
    }
  }();

  /// 旧数据只有 `pinned`，都是全局置顶，时间未知。
  SessionPin? get pin =>
      session.pin ?? (session.pinned ?? false ? const SessionPin(scope: PinScope.global, at: 0) : null);

  /// 能进对话分组。
  bool get groupable => !isAgent && !isTopic && !isSubagent;

  String? get groupId => groupable ? session.group?.id : null;

  int? get _remindAt => isAgent || isTopic ? null : session.snoozedUntil;

  /// 提醒时间到了，用户还没看过。
  bool get due => switch (_remindAt) {
    null => false,
    final at => at <= _tasks.now.millisecondsSinceEpoch,
  };

  /// 还没到提醒时间。它或子对话要用户处理时提前回来。
  bool get snoozed => _remindAt != null && !due && !needsUser && needBelow == null;

  ExecutionStatus? get _result => computer.activityOf(session.id)?.status;

  int get waitingCount => computer.activityOf(session.id)?.waitingCount ?? 0;

  late final bool _waiting = computer.waitingIn(session.id);

  /// 出错还没看过。子 Agent 的由上级处理。
  bool get failureUnseen => _result == ExecutionStatus.failed && !isSubagent && computer.unseen(session.id);

  /// 包括原生子 Agent 的待办，独立委派仍单独列出。
  bool get needsUser => _waiting || failureUnseen;

  /// 子对话里要用户处理的，取最要紧的状态，没有时为 null。收起时要在这一行标出来。
  late final TaskStatus? needBelow = () {
    final needs = [
      for (final task in children) ...[
        if (task._waiting) TaskStatus.waiting else if (task.failureUnseen) TaskStatus.failed,
        ?task.needBelow,
      ],
    ];
    return needs.contains(TaskStatus.waiting) ? TaskStatus.waiting : needs.firstOrNull;
  }();

  /// 自己或子对话还在进行，等用户处理的也算。断线前还在进行的算在内，见 [running]。
  late final bool busy =
      const {TaskStatus.waiting, TaskStatus.running, TaskStatus.background, TaskStatus.stale}.contains(status) ||
      children.any((task) => task.busy);

  /// 缓冲期内保留运行中的位置。
  late final bool running =
      computer.showRunning && const {TaskStatus.waiting, TaskStatus.running, TaskStatus.background}.contains(status) ||
      children.any((task) => task.running);

  late final TaskStatus status = () {
    final live = computer.showRunning;
    if (_waiting) return TaskStatus.waiting;
    if (_result == ExecutionStatus.running) return live ? TaskStatus.running : TaskStatus.stale;
    if (due) return TaskStatus.unread;
    if (_result == ExecutionStatus.failed) return TaskStatus.failed;
    if (session.background ?? false) return live ? TaskStatus.background : TaskStatus.stale;
    // 被中断的不等它派到别处的任务。
    if (_result == ExecutionStatus.cancelled) return TaskStatus.idle;
    final below = [...dispatched, ...children.where((task) => task.isSubagent)].where((task) => task.busy);
    if (below.isNotEmpty) return live && below.any((task) => task.running) ? TaskStatus.background : TaskStatus.stale;
    if (_result == ExecutionStatus.completed && !isSubagent && computer.unseen(session.id)) return TaskStatus.unread;
    return TaskStatus.idle;
  }();

  /// Agent 图标变暗：提示词缓存已到期或没有记录。正在启动、回复或等用户处理时不变暗。
  late final bool dimAgent =
      !_waiting &&
      _result != ExecutionStatus.running &&
      computer.openConversation(session.id)?.sending != true &&
      promptCacheExpired(
        session,
        computer.activityOf(session.id),
        known: computer.reportsCache,
        harness: harness,
        defaultModelId: computer.agent(session.runtimeId, session.remote)?.defaultModelId,
        now: _tasks.now,
      );

  /// 最近活动的时间，子对话的也算。
  late final int latest = children.map((task) => task.latest).fold(computer.activeAt(session), max);

  late final int lastUserMessageAt =
      computer.activityOf(session.id)?.lastUserMessageAt ??
      computer.openConversation(session.id)?.recentPage?.lastUserMessageAt ??
      -1;

  /// 所在的项目，找不到时算“无项目”。
  late final Folder folder = _tasks.folderOf(computer, session.projectId);

  /// 对话实际所在的项目。多个工作树共用一行时，各自保留自己的头像。
  late final Project? project = folder.projects.where((item) => item.id == session.projectId).firstOrNull;

  String? get branch => computer.branchOf(session);

  /// Agent 名。在其他电脑上运行的，要从那台电脑查。
  String? get harness => session.remote == null
      ? computer.harnesses[session.runtimeId]
      : _tasks.computers.map((item) => item.harnesses[session.runtimeId]).nonNulls.firstOrNull;
}

/// 对话分组，[tasks] 是全部成员，或在某一处列出的几个。
typedef ChatGroup = ({String id, String name, List<Task> tasks});

/// 任务页里的一个项目，或一台电脑的“无项目”。
class Folder {
  Folder(this.computer);

  final Computer computer;

  /// 同一仓库的几个 worktree 归到一起，代表它们的在最前。“无项目”没有。
  final projects = <Project>[];
  final pins = <Task>[];
  final chats = <ChatGroup>[];

  /// 没置顶也没分组的。
  final tasks = <Task>[];

  /// 有对话显示在别处：置顶、稍后提醒或跨项目的对话分组。
  bool moved = false;

  Project? get project => projects.firstOrNull;
  SavedGroup? get group => projects.map((project) => project.group).nonNulls.firstOrNull;
  String get key => '${computer.host.id}/${project?.id ?? ''}';

  /// 这里列出的全部对话。
  List<Task> get all => [...pins, for (final chat in chats) ...chat.tasks, ...tasks];
}

/// 项目分组，成员可以在不同电脑上。
class ProjectGroup {
  ProjectGroup(this.id, this.name);

  final String id;
  final String name;
  final folders = <Folder>[];

  /// 成员在不同项目里的对话分组。
  final chats = <ChatGroup>[];

  /// 成员在不同电脑上，要放在各台电脑的上面。
  bool get spread => folders.any((folder) => folder.computer != folders.first.computer);

  /// 这里列出的全部对话。
  List<Task> get all => [for (final chat in chats) ...chat.tasks, for (final folder in folders) ...folder.all];
}

/// 一台电脑下面的内容。
typedef ComputerTasks = ({List<Task> pins, List<ProjectGroup> groups, List<Folder> folders});

/// 各台电脑上的对话在 [now] 这一刻的归类。两种视图共用，每个顶层对话只归到一处。
///
/// 派出、分组这些关系按全部 [computers] 算，列出的只有 [shown] 上的。
class Tasks {
  Tasks(Iterable<Computer> computers, {List<Computer>? shown, DateTime? now})
    : computers = [...computers],
      shown = shown ?? [...computers],
      now = now ?? DateTime.now() {
    for (final computer in this.computers) {
      _folders[computer] = _foldersOf(computer);
      _scratch[computer] = Folder(computer);
      final sessions = computer.sessions ?? const <Session>[];
      final mains = {for (final session in sessions) ?session.topicOf};
      for (final session in sessions) {
        _byId[session.id] = Task._(
          this,
          computer,
          session,
          isAgent: mains.contains(session.id) || computer.coordinates(session),
        );
      }
    }
    final subagents = <Task, List<Task>>{};
    final top = <Task>[];
    // 列表里新的在前。倒过来排，同一时刻开始的子 Agent 也有固定的先后。
    for (final task in all.toList().reversed) {
      final Session(:parentSessionId, :topicOf, :delegatedFrom) = task.session;
      if (task.isSubagent) {
        _byId[parentSessionId]?.children.add(task);
        if (task.root != task) (subagents[task.root] ??= []).add(task);
        continue;
      }
      final from = _byId[delegatedFrom?.sessionId];
      task.dispatcher = from;
      from?.dispatched.add(task);
      final parent = topicOf != null
          ? _byId[topicOf]
          : from != null && task.behind == null && from.computer == task.computer && from.folder == task.folder
          ? from
          : null;
      parent == null || task.isAgent ? top.add(task) : parent.children.add(task);
    }
    for (final siblings in subagents.values.where((siblings) => siblings.length > 1)) {
      siblings.sort((a, b) => (a.session.createdAt ?? 0).compareTo(b.session.createdAt ?? 0));
      for (final (index, task) in siblings.indexed) {
        task.number = index + 1;
      }
    }
    for (final task in all) {
      task.children.sort(_byLatest);
    }
    for (final task in top..sort(_byLatest)) {
      if (task.isAgent) {
        if (_shows(task.computer)) agents.add(task);
        continue;
      }
      if (task.behind case final agent?) {
        agent.sent.add(task);
        // 只列在 Domo 自己的页面里，用户置顶的除外。
        if (task.pin == null) continue;
      }
      if (!_shows(task.computer)) continue;
      (task.snoozed
              ? snoozed
              : task.pin?.scope == PinScope.global
              ? pinned
              : others)
          .add(task);
    }
    agents.sort(_byUserMessage);
    snoozed.sort((a, b) => a.session.snoozedUntil!.compareTo(b.session.snoozedUntil!));
    pinned.sort(_byPin);
    _arrange();
  }

  /// 按项目时各放在哪里。对话分组放在能装下全部成员的一层，装不下时各项目分别列出自己的。
  void _arrange() {
    final names = savedGroups(computers, UpdateGroupList.projects);
    for (final folder in _folders.values.expand((folders) => folders.values.toSet())) {
      if (folder.group case SavedGroup(:final id)) {
        final group = projectGroups[id] ??= ProjectGroup(id, names[id]!.name);
        if (_shows(folder.computer)) group.folders.add(folder);
      }
    }
    final grouped = <String, List<Task>>{};
    for (final task in others) {
      final Task(:folder, :groupId) = task;
      switch (task.pin?.scope) {
        case PinScope.device:
          (_pins[task.computer] ??= [])
            ..add(task)
            ..sort(_byPin);
          folder.moved = true;
        case PinScope.project:
          folder.pins
            ..add(task)
            ..sort(_byPin);
        case _ when groupId != null:
          (grouped[groupId] ??= []).add(task);
        case _:
          folder.tasks.add(task);
      }
    }
    for (final task in [...pinned, ...snoozed]) {
      task.folder.moved = true;
    }
    for (final MapEntry(key: id, value: shown) in grouped.entries) {
      final chat = chats[id]!;
      if (_spanOf(chat) case final group?) {
        group.chats.add((id: id, name: chat.name, tasks: shown));
        for (final task in shown) {
          task.folder.moved = true;
        }
        continue;
      }
      for (final folder in {for (final task in shown) task.folder}) {
        folder.chats.add((
          id: id,
          name: chat.name,
          tasks: [
            for (final task in shown)
              if (task.folder == folder) task,
          ],
        ));
      }
    }
  }

  final List<Computer> computers;
  final List<Computer> shown;
  final DateTime now;
  final _byId = <String, Task>{};

  /// 各台电脑上的项目，按项目 ID 查。同一仓库的几个 worktree 是同一个。
  final _folders = <Computer, Map<String, Folder>>{};
  final _scratch = <Computer, Folder>{};
  final _pins = <Computer, List<Task>>{};

  bool _shows(Computer computer) => shown.contains(computer);

  Iterable<Task> get all => _byId.values;

  /// [shown] 上的全部对话。
  Iterable<Task> get listed => all.where((task) => _shows(task.computer));

  /// 一台电脑上等用户处理的对话数，Domo 自己的也算。
  int needsOn(Computer computer) => {
    for (final task in all)
      if (task.computer == computer && task.needsUser) task.root,
  }.length;
  Task? find(String? id) => _byId[id];

  final agents = <Task>[];

  /// 还没到提醒时间的，先到的在前。
  final snoozed = <Task>[];

  /// 全局置顶，后置顶的在前。
  final pinned = <Task>[];

  /// 其余的顶层对话，最近活动的在前。
  final others = <Task>[];

  /// 现有的对话分组和它们的全部成员，不管显示在哪里。
  late final Map<String, ChatGroup> chats = () {
    final names = savedGroups(computers, UpdateGroupList.sessions);
    final chats = <String, ChatGroup>{};
    for (final task in all) {
      if (task.groupId case final id?) (chats[id] ??= (id: id, name: names[id]!.name, tasks: [])).tasks.add(task);
    }
    return chats;
  }();

  /// 现有的项目分组。只列出 [shown] 上的成员，可能一个也没有。
  final projectGroups = <String, ProjectGroup>{};

  /// 成员在同一个项目，或都在同一个项目分组里，才能归到一组。
  static bool _together(Set<Folder> folders) =>
      folders.length < 2 ||
      switch ({for (final folder in folders) folder.group?.id}.toList()) {
        [_?] => true,
        _ => false,
      };

  /// [folder] 里的对话能不能加入一个对话分组。[moving] 是要换过去的那个对话，它现在在哪里不算。
  bool accepts(String groupId, Folder folder, {Task? moving}) => _together({
    folder,
    for (final task in chats[groupId]?.tasks ?? const <Task>[])
      if (task != moving) task.folder,
  });

  /// 成员在不同项目、但都在同一个项目分组里时，返回那个项目分组。
  ProjectGroup? _spanOf(ChatGroup chat) {
    final folders = {for (final task in chat.tasks) task.folder};
    return folders.length > 1 && _together(folders) ? projectGroups[folders.first.group!.id] : null;
  }

  /// 一个项目分组在所有电脑上的成员。
  Iterable<Folder> foldersIn(String groupId) => {
    for (final folders in _folders.values) ...folders.values.where((folder) => folder.group?.id == groupId),
  };

  /// [folders] 离开现在的项目分组后，要退出跨项目的对话分组的对话。
  List<Task> leaving(Iterable<Folder> folders) => [
    for (final chat in chats.values)
      if (_spanOf(chat) != null)
        for (final task in chat.tasks)
          if (folders.contains(task.folder)) task,
  ];

  /// 一台电脑上的一个项目，没登记时是“无项目”。
  Folder folderOf(Computer computer, String? projectId) => _folders[computer]![projectId] ?? _scratch[computer]!;

  /// 下一次有提醒到期的时间。
  DateTime? get nextReminder => switch ([for (final task in snoozed) task.session.snoozedUntil!]) {
    [] => null,
    [final first, ...] => DateTime.fromMillisecondsSinceEpoch(first),
  };

  /// 按项目时放在各台电脑上面的项目分组。
  List<ProjectGroup> get spread => [...projectGroups.values.where((group) => group.spread)];

  /// 按项目时一台电脑下面的内容。项目按电脑给的顺序，“无项目”在最后，没有对话时不列。
  ComputerTasks on(Computer computer) => (
    pins: _pins[computer] ?? const [],
    groups: [
      ...projectGroups.values.where((group) => !group.spread && group.folders.firstOrNull?.computer == computer),
    ],
    folders: [
      ..._folders[computer]!.values.toSet().where((folder) => folder.group == null),
      if (_scratch[computer]! case final scratch when scratch.all.isNotEmpty) scratch,
    ],
  );

  /// 状态视图的分区。每个对话单独归类，不看分组。
  ///
  /// 原生子 Agent 归所属对话。委派需要处理时，父对话留在原来的分区。[reviewing] 是跑完后刚看过、还没离开的，
  /// 仍算待查看。
  Map<TaskPlace, List<Task>> byActivity(RecentRange range, {String? reviewing}) {
    final since = range.since(now).millisecondsSinceEpoch;
    final places = <TaskPlace, List<Task>>{};
    for (final task in others) {
      (places[_placeOf(task, since, reviewing)] ??= []).add(task);
    }
    return places;
  }

  static TaskPlace _placeOf(Task task, int since, String? reviewing) {
    if (task.needsUser) return TaskPlace.needsYou;
    if (task.due) return TaskPlace.review;
    if (task.running) return TaskPlace.running;
    if (task.status == TaskStatus.unread || task.session.id == reviewing) return TaskPlace.review;
    return task.latest >= since ? TaskPlace.recent : TaskPlace.earlier;
  }

  /// 收起时要让人看到的状态。看过的出错不算，子 Agent 只看要不要用户处理。
  static TaskStatus mostUrgent(Iterable<Task> tasks) => tasks.fold(TaskStatus.idle, (known, task) {
    final below = mostUrgent(task.children);
    final own = switch (task.status) {
      TaskStatus.failed when !task.failureUnseen => TaskStatus.idle,
      final status when task.isSubagent && status != TaskStatus.waiting => TaskStatus.idle,
      final status => status,
    };
    return TaskStatus.values[[known.index, below.index, own.index].reduce(min)];
  });

  static int _byLatest(Task a, Task b) => b.latest.compareTo(a.latest);

  // 只看 Domo 主对话里用户发出的消息，话题和后台工作不影响位置。
  static int _byUserMessage(Task a, Task b) {
    final order = b.lastUserMessageAt.compareTo(a.lastUserMessageAt);
    return order != 0 ? order : (b.session.createdAt ?? 0).compareTo(a.session.createdAt ?? 0);
  }

  static int _byPin(Task a, Task b) => b.pin!.at.compareTo(a.pin!.at);

  /// 同一仓库的几个 worktree 由主工作树代表，没登记主工作树时是第一个。不含“无项目”。
  static Map<String, Folder> _foldersOf(Computer computer) {
    final repositories = <(String, String), Folder>{};
    final folders = <String, Folder>{};
    for (final project in computer.projects) {
      if (project.kind == ProjectKind.scratch) continue;
      final key = repositoryFolder(project);
      final folder = key == null ? Folder(computer) : repositories[key] ??= Folder(computer);
      folder.projects.insert(project.repository?.worktree ?? true ? folder.projects.length : 0, project);
      folders[project.id] = folder;
    }
    return folders;
  }
}

/// 只把同一仓库不同工作树下相同的子目录合并。
(String, String)? repositoryFolder(Project project) {
  final repo = project.repository;
  if (repo == null || !project.path.startsWith(repo.root)) return null;
  return (repo.id, project.path.substring(repo.root.length));
}

/// 各台电脑上现有的项目分组或对话分组。名字不同时取最后改的。
Map<String, SavedGroup> savedGroups(Iterable<Computer> computers, UpdateGroupList list) {
  final groups = <String, SavedGroup>{};
  for (final group in computers.expand((computer) => computer.groupsIn(list))) {
    if (group.updatedAt > (groups[group.id]?.updatedAt ?? -1)) groups[group.id] = group;
  }
  return groups;
}
