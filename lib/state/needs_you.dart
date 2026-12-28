import 'tasks.dart';

/// 每个独立对话一行。保留实际发起请求的会话，审批和回答要交还给它们。
typedef NeedsYou = ({Task task, List<Task> sources, bool failed});

/// Domo 自己的请求标在 Domo 行上，原生子 Agent 的请求也能从这里处理。
List<NeedsYou> needsYou(Tasks tasks) {
  final groups = <Task, List<Task>>{};
  for (final task in tasks.listed) {
    if (task.isAgent) continue;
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
