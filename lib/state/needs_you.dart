import 'package:tenon_protocol/tenon_protocol.dart';

import 'computer.dart';

/// 一个等用户处理的会话。[session] 是子助手时，[task] 是它所属的任务，否则两者相同。
///
/// 子助手没有自己的名字，一个任务有多个时用 [number] 区分，按开始的先后从 1 编号。
typedef NeedsYou = ({Computer computer, Session session, Session task, int? number, int count});

/// 所有电脑上等用户处理的会话，最近活动的在前。子助手单独列出，不并入上级。
List<NeedsYou> needsYou(Iterable<Computer> computers) {
  final entries = <NeedsYou>[];
  for (final computer in computers) {
    final byId = {for (final session in computer.sessions ?? const <Session>[]) session.id: session};
    Session taskOf(Session session) => switch (byId[session.parentSessionId]) {
      null => session,
      final parent => taskOf(parent),
    };
    final subagents = <String, List<Session>>{};
    // 列表里新的在前。倒过来排，同一时刻开始的也有固定的先后。
    for (final session in byId.values.toList().reversed) {
      final task = taskOf(session);
      if (task != session) (subagents[task.id] ??= []).add(session);
    }
    for (final siblings in subagents.values) {
      siblings.sort((a, b) => (a.createdAt ?? 0).compareTo(b.createdAt ?? 0));
    }
    for (final session in byId.values) {
      final count = computer.activityOf(session.id)?.waitingCount ?? 0;
      if (count == 0) continue;
      final task = taskOf(session);
      final siblings = subagents[task.id] ?? const [];
      entries.add((
        computer: computer,
        session: session,
        task: task,
        number: task != session && siblings.length > 1 ? siblings.indexOf(session) + 1 : null,
        count: count,
      ));
    }
  }
  int activeAt(NeedsYou entry) => entry.computer.activeAt(entry.session);
  return entries..sort((a, b) => activeAt(b).compareTo(activeAt(a)));
}
