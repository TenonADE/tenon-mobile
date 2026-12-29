import 'package:flutter/foundation.dart';

import 'computer.dart';
import 'conversation.dart';
import 'tasks.dart';

/// 每个独立对话一行。保留实际发起请求的会话，审批和回答要交还给它们。
typedef NeedsYou = ({Task task, List<Task> sources, bool failed});

/// Domo 自己的请求标在 Domo 行上，[agents] 为 true 时才算。原生子 Agent 的请求也能从这里处理。
List<NeedsYou> needsYou(Tasks tasks, {bool agents = false}) {
  final groups = <Task, List<Task>>{};
  for (final task in tasks.listed) {
    if (task.isAgent && !agents) continue;
    if (task.waitingCount > 0) {
      (groups[task.root] ??= []).add(task);
    } else if (task.failureUnseen) {
      groups[task] ??= [];
    }
  }
  final entries = [
    for (final MapEntry(key: task, value: sources) in groups.entries)
      (task: task, sources: sources, failed: sources.isEmpty),
  ];
  return entries..sort((a, b) => a.failed == b.failed ? b.task.latest.compareTo(a.task.latest) : (a.failed ? 1 : -1));
}

/// 在对话 [id] 里替别的会话显示的：它的子 Agent（可以有多层）等处理的，以及 Domo 派出的任务里等处理和出错还没看过的。
List<Task> needsInside(Tasks tasks, String id) {
  bool below(Task? task) =>
      task != null &&
      task.isSubagent &&
      (task.session.parentSessionId == id || below(tasks.find(task.session.parentSessionId)));
  return [
    for (final task in tasks.all.toList().reversed)
      if ((task.waitingCount > 0 || task.failureUnseen) && (below(task) || task.behind?.session.id == id)) task,
  ];
}

/// 看着对话 [id] 时，别处还有哪些。这一页里能处理的不算。
List<NeedsYou> needsElsewhere(Tasks tasks, String id) {
  final here = {id, for (final task in needsInside(tasks, id)) task.session.id};
  bool away(Task task) => !here.contains(task.session.id);
  return [
    for (final (:task, :sources, :failed) in needsYou(tasks, agents: true))
      if (failed ? away(task) : sources.any(away)) (task: task, sources: [...sources.where(away)], failed: failed),
  ];
}

/// 会话页开着时跟踪 [needsInside]，并订阅等处理的那些会话。先出现的在前，新的接在后面，已有的不换位置。
class InsideNeeds extends ChangeNotifier {
  InsideNeeds(this._computers, this._all, this._id) {
    _computers.addListener(_sync);
    _sync();
  }

  final Listenable _computers;
  final Iterable<Computer> Function() _all;
  final String _id;
  final _tasks = <String, Task>{};
  final _chats = <String, Conversation>{};

  /// 出错的没有 [Conversation]，要打开那个对话看。
  Iterable<(Task, Conversation?)> get entries => _tasks.entries.map((entry) => (entry.value, _chats[entry.key]));

  void _sync() {
    final now = {for (final task in needsInside(Tasks(_all()), _id)) task.session.id: task};
    if (now.isEmpty && _tasks.isEmpty) return;
    _tasks
      ..removeWhere((id, _) => !now.containsKey(id))
      ..addAll(now);
    for (final id in [..._chats.keys]) {
      if ((now[id]?.waitingCount ?? 0) == 0) _close(id);
    }
    for (final Task(:computer, :session, :waitingCount) in now.values) {
      if (waitingCount == 0 || _chats.containsKey(session.id)) continue;
      // 待处理条目不论多早都会给出，其他内容只取一条。
      _chats[session.id] = computer.conversation(session.id)
        ..open(limit: 1, offline: !computer.usable)
        ..addListener(notifyListeners);
    }
    notifyListeners();
  }

  void _close(String id) => _chats.remove(id)!
    ..removeListener(notifyListeners)
    ..close();

  @override
  void dispose() {
    _computers.removeListener(_sync);
    [..._chats.keys].forEach(_close);
    super.dispose();
  }
}
