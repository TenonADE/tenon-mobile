import 'tasks.dart';

/// 一个等用户处理的会话，可以是子助手，它没有自己的名字，要写明所属的任务。
///
/// [failed] 表示没有要回答的，只是出错还没看过。
typedef NeedsYou = ({Task task, int count, bool failed});

/// 所有电脑上等用户处理的会话，出错的排在后面，各自最近活动的在前。子助手单独列出，不并入上级。
List<NeedsYou> needsYou(Tasks tasks) {
  final entries = <NeedsYou>[];
  for (final task in tasks.all) {
    final waiting = task.computer.activityOf(task.session.id)?.waitingCount ?? 0;
    if (waiting == 0 && !task.failureUnseen) continue;
    entries.add((task: task, count: waiting == 0 ? 1 : waiting, failed: waiting == 0));
  }
  int activeAt(NeedsYou entry) => entry.task.computer.activeAt(entry.task.session);
  return entries..sort((a, b) => a.failed == b.failed ? activeAt(b).compareTo(activeAt(a)) : (a.failed ? 1 : -1));
}

/// 一共几件。
int countNeeds(Iterable<NeedsYou> entries) => entries.fold(0, (sum, entry) => sum + entry.count);
