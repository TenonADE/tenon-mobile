import 'dart:math';

import 'package:tenon_protocol/tenon_protocol.dart';

import 'computer.dart';

/// 对话在行尾显示的状态，越靠前越要紧。
enum TaskStatus { waiting, failed, running, background, unread, idle }

/// 活动视图的分区，每个对话归入第一个符合的。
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

  /// 总管。解绑后还带着话题的也算。
  final bool isAgent;

  /// 派出它的对话。不是派出的，或查不到派出方时为 null。
  Task? dispatcher;

  /// 它派出的对话，可能在其他项目或其他电脑上。
  final dispatched = <Task>[];

  /// 挂在它下面的：原生子助手、同一项目内派出的子对话、总管的话题。
  final children = <Task>[];

  /// 原生子助手所属的任务，其他对话是它自己。
  late final Task root = isSubagent ? (_tasks._byId[session.parentSessionId]?.root ?? this) : this;

  /// 所属任务有多个子助手时的编号，按开始的先后从 1 编。
  int? number;

  bool get isSubagent => session.kind == SessionKind.subagent;
  bool get isTopic => session.topicOf != null;
  bool get byAgent => dispatcher?.isAgent ?? false;

  /// 旧数据只有 `pinned`，都是全局置顶，时间未知。
  SessionPin? get pin =>
      session.pin ?? (session.pinned ?? false ? const SessionPin(scope: PinScope.global, at: 0) : null);

  /// 从其他电脑派来的，分不清是不是总管派出的，也不能分组。
  bool get groupable => !isAgent && !isTopic && !byAgent && session.delegatedFrom?.peerId == null;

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

  bool get _waiting => (computer.activityOf(session.id)?.waitingCount ?? 0) > 0;

  /// 出错还没看过。总管派出的由总管处理，子助手的由上级处理。
  bool get failureUnseen => _result == ExecutionStatus.failed && !byAgent && !isSubagent && computer.unseen(session.id);

  /// 自己要用户处理，子对话的不算，它们单独进“需要你”。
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

  /// 自己或子对话还在进行，等用户处理的也算。
  late final bool busy =
      const {TaskStatus.waiting, TaskStatus.running, TaskStatus.background}.contains(status) ||
      children.any((task) => task.busy);

  late final TaskStatus status = () {
    if (_waiting) return TaskStatus.waiting;
    if (_result == ExecutionStatus.running) return TaskStatus.running;
    if (_result == ExecutionStatus.failed) return TaskStatus.failed;
    if (due) return TaskStatus.unread;
    if ([...dispatched, ...children.where((task) => task.isSubagent)].any((task) => task.busy)) {
      return TaskStatus.background;
    }
    if (_result == ExecutionStatus.completed && !isSubagent && computer.unseen(session.id)) return TaskStatus.unread;
    return TaskStatus.idle;
  }();

  /// 最近活动的时间，子对话的也算。
  late final int latest = children.map((task) => task.latest).fold(computer.activeAt(session), max);

  /// 所在项目。同一仓库的几个 worktree 用主工作树代表，“无项目”和找不到项目时为 null。
  Project? get project => _tasks._folders[computer]![session.projectId];

  /// 工作区游离在某次提交上时没有分支，不能把项目的分支当作它的。
  String? get branch => session.workspace == null
      ? computer.projects.where((item) => item.id == session.projectId).firstOrNull?.repository?.branch
      : session.workspace!.branch;

  /// 助手名。在其他电脑上运行的，要从那台电脑查。
  String? get harness => session.remote == null
      ? computer.harnesses[session.runtimeId]
      : _tasks.computers.map((item) => item.harnesses[session.runtimeId]).nonNulls.firstOrNull;
}

/// 一个对话，或一个对话分组在这个位置的几个成员。
typedef TaskBlock = ({String? groupId, List<Task> tasks});

/// 任务页里的一个项目，[projects] 是同一仓库的几个 worktree，代表它的在最前。“无项目”没有。
class Folder {
  Folder(this.computer, this.projects);

  final Computer computer;
  final List<Project> projects;
  final pins = <Task>[];
  final tasks = <Task>[];

  /// 有对话显示在别处：置顶或稍后提醒。
  bool moved = false;

  Project? get project => projects.firstOrNull;
  Group? get group => projects.map((project) => project.group).nonNulls.firstOrNull;
  String get key => '${computer.host.id}/${project?.id ?? ''}';
}

/// 一台电脑下面的内容。
typedef ComputerTasks = ({List<Task> pins, Map<String, List<Folder>> groups, List<Folder> folders});

/// 各台电脑上的对话在 [now] 这一刻的归类。两种视图共用，每个顶层对话只归到一处。
class Tasks {
  Tasks(Iterable<Computer> computers, {DateTime? now}) : computers = [...computers], now = now ?? DateTime.now() {
    for (final computer in this.computers) {
      _folders[computer] = _foldersOf(computer.projects);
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
    // 列表里新的在前。倒过来排，同一时刻开始的子助手也有固定的先后。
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
          : from != null && !from.isAgent && from.computer == task.computer && from.project == task.project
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
      (task.isAgent
              ? agents
              : task.snoozed
              ? snoozed
              : task.pin?.scope == PinScope.global
              ? pinned
              : others)
          .add(task);
    }
    snoozed.sort((a, b) => a.session.snoozedUntil!.compareTo(b.session.snoozedUntil!));
    pinned.sort(_byPin);
  }

  final List<Computer> computers;
  final DateTime now;
  final _byId = <String, Task>{};
  final _folders = <Computer, Map<String, Project>>{};

  Iterable<Task> get all => _byId.values;

  final agents = <Task>[];

  /// 还没到提醒时间的，先到的在前。
  final snoozed = <Task>[];

  /// 全局置顶，后置顶的在前。
  final pinned = <Task>[];

  /// 其余的顶层对话，最近活动的在前。
  final others = <Task>[];

  /// 现有的对话分组和名字。
  late final Map<String, SessionGroup> groups = chatGroups(computers);

  /// 一个对话分组的全部成员。
  List<Task> members(String groupId) => [
    for (final task in all)
      if (task.groupId == groupId) task,
  ];

  /// 下一次有提醒到期的时间。
  DateTime? get nextReminder => switch ([for (final task in snoozed) task.session.snoozedUntil!]) {
    [] => null,
    [final first, ...] => DateTime.fromMillisecondsSinceEpoch(first),
  };

  /// 按文件夹时一台电脑下面的内容。项目按电脑给的顺序，“无项目”在最后。
  ComputerTasks on(Computer computer) {
    final folders = <String?, Folder>{};
    for (final project in computer.projects) {
      final main = _folders[computer]![project.id];
      if (main == null) continue;
      final folder = folders[main.id] ??= Folder(computer, []);
      project == main ? folder.projects.insert(0, project) : folder.projects.add(project);
    }
    Folder of(Task task) => folders[task.project?.id] ??= Folder(computer, []);
    final pins = <Task>[];
    for (final task in others.where((task) => task.computer == computer)) {
      switch (task.pin?.scope) {
        case PinScope.device:
          pins.add(task);
          of(task).moved = true;
        case PinScope.project:
          of(task).pins.add(task);
        case _:
          of(task).tasks.add(task);
      }
    }
    for (final task in [...pinned, ...snoozed]) {
      // 只为标记，不能因此多出一个空的“无项目”。
      if (task.computer == computer) folders[task.project?.id]?.moved = true;
    }
    if (folders[null] case final scratch? when scratch.pins.isEmpty && scratch.tasks.isEmpty) folders.remove(null);
    final groups = <String, List<Folder>>{};
    for (final folder in folders.values) {
      folder.pins.sort(_byPin);
      if (folder.group case final group?) (groups[group.id] ??= []).add(folder);
    }
    final scratch = folders.remove(null);
    return (
      pins: pins..sort(_byPin),
      groups: groups,
      folders: [...folders.values.where((folder) => folder.group == null), ?scratch],
    );
  }

  /// 活动视图的分区。总管派出的不单独列出，提醒到期的除外。
  ///
  /// 对话分组的成员整组放在最靠前的分区，要用户处理的仍按单个归类。只看对话自己要不要处理，
  /// 子对话要处理时父对话留在原来的分区。
  Map<TaskPlace, List<Task>> byActivity(RecentRange range) {
    final since = range.since(now).millisecondsSinceEpoch;
    final shown = others.where((task) => !task.byAgent || task.due);
    final places = {for (final task in shown) task: _placeOf(task, since)};
    final groupPlaces = <String, TaskPlace>{};
    for (final MapEntry(key: task, value: place) in places.entries) {
      if (place == TaskPlace.needsYou) continue;
      if (task.groupId case final id?) {
        groupPlaces.update(id, (known) => place.index < known.index ? place : known, ifAbsent: () => place);
      }
    }
    final result = <TaskPlace, List<Task>>{};
    for (final MapEntry(key: task, value: own) in places.entries) {
      final place = own == TaskPlace.needsYou ? own : groupPlaces[task.groupId] ?? own;
      (result[place] ??= []).add(task);
    }
    return result;
  }

  static TaskPlace _placeOf(Task task, int since) {
    if (task.needsUser) return TaskPlace.needsYou;
    if (task.due) return TaskPlace.review;
    if (task.busy) return TaskPlace.running;
    if (task.status == TaskStatus.unread) return TaskPlace.review;
    return task.latest >= since ? TaskPlace.recent : TaskPlace.earlier;
  }

  /// 分组排在没分组的前面，各自保持原来的顺序。
  static List<TaskBlock> blocks(List<Task> tasks) {
    final groups = <String, List<Task>>{};
    for (final task in tasks) {
      if (task.groupId case final id?) (groups[id] ??= []).add(task);
    }
    return [
      for (final MapEntry(key: id, value: tasks) in groups.entries) (groupId: id, tasks: tasks),
      for (final task in tasks)
        if (task.groupId == null) (groupId: null, tasks: [task]),
    ];
  }

  /// 收起时要让人看到的状态。子助手只看要不要用户处理。
  static TaskStatus mostUrgent(Iterable<Task> tasks) => tasks.fold(TaskStatus.idle, (known, task) {
    final below = mostUrgent(task.children);
    final own = task.isSubagent && task.status != TaskStatus.waiting ? TaskStatus.idle : task.status;
    return TaskStatus.values[[known.index, below.index, own.index].reduce(min)];
  });

  static int _byLatest(Task a, Task b) => b.latest.compareTo(a.latest);

  static int _byPin(Task a, Task b) => b.pin!.at.compareTo(a.pin!.at);

  /// 各个项目由谁代表：同一仓库的几个 worktree 归到主工作树，没登记主工作树时归到第一个。不含“无项目”。
  static Map<String, Project> _foldersOf(List<Project> projects) {
    final mains = <String, Project>{};
    for (final project in projects) {
      if (project.repository case final repository?) {
        if (!repository.worktree || !mains.containsKey(repository.id)) mains[repository.id] = project;
      }
    }
    return {
      for (final project in projects)
        if (project.kind != ProjectKind.scratch) project.id: mains[project.repository?.id] ?? project,
    };
  }
}

/// 各台电脑上现有的对话分组。名字不同时取最后改的。
Map<String, SessionGroup> chatGroups(Iterable<Computer> computers) {
  final groups = <String, SessionGroup>{};
  for (final computer in computers) {
    for (final Session(:group) in computer.sessions ?? const <Session>[]) {
      if (group != null && group.updatedAt > (groups[group.id]?.updatedAt ?? -1)) groups[group.id] = group;
    }
  }
  return groups;
}
