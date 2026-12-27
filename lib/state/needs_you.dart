import 'tasks.dart';

/// 一个等用户处理的会话，可以是子 Agent，它没有自己的名字，要写明所属的任务。
///
/// [failed] 表示没有要回答的，只是出错还没看过。
typedef NeedsYou = ({Task task, bool failed});

/// 所有电脑上等用户处理的会话，出错的排在后面，各自最近活动的在前。子 Agent 单独列出，不并入上级。
///
/// Domo 自己的不算，标在它自己那一行，见 [Task.needsUser]。
List<NeedsYou> needsYou(Tasks tasks) {
  final entries = <NeedsYou>[
    for (final task in tasks.all)
      if (!task.isAgent && task.needsUser) (task: task, failed: task.status != TaskStatus.waiting),
  ];
  int activeAt(NeedsYou entry) => entry.task.computer.activeAt(entry.task.session);
  return entries..sort((a, b) => a.failed == b.failed ? activeAt(b).compareTo(activeAt(a)) : (a.failed ? 1 : -1));
}
