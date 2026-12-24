import 'package:tenon_protocol/tenon_protocol.dart';

import 'computer.dart';
import 'tasks.dart';

/// 一个等用户处理的会话。[session] 是子助手时，[task] 是它所属的任务，否则两者相同。
///
/// 子助手没有自己的名字，一个任务有多个时用 [number] 区分，按开始的先后从 1 编号。
/// [failed] 表示没有要回答的，只是出错还没看过。[agent] 表示它是 Domo，任务页标在它自己那一行。
typedef NeedsYou = ({
  Computer computer,
  Session session,
  Session task,
  int? number,
  int count,
  bool failed,
  bool agent,
});

/// 所有电脑上等用户处理的会话，出错的排在后面，各自最近活动的在前。子助手单独列出，不并入上级。
List<NeedsYou> needsYou(Tasks tasks) {
  final entries = <NeedsYou>[];
  for (final task in tasks.all) {
    final Task(:computer, :session, :failureUnseen) = task;
    final waiting = computer.activityOf(session.id)?.waitingCount ?? 0;
    if (waiting == 0 && !failureUnseen) continue;
    entries.add((
      computer: computer,
      session: session,
      task: task.root.session,
      number: task.number,
      count: waiting == 0 ? 1 : waiting,
      failed: waiting == 0,
      agent: task.isAgent,
    ));
  }
  int activeAt(NeedsYou entry) => entry.computer.activeAt(entry.session);
  return entries..sort((a, b) => a.failed == b.failed ? activeAt(b).compareTo(activeAt(a)) : (a.failed ? 1 : -1));
}

/// 一共几件。
int countNeeds(Iterable<NeedsYou> entries) => entries.fold(0, (sum, entry) => sum + entry.count);
