import 'package:tenon_protocol/tenon_protocol.dart';

import 'computer.dart';

/// 一个等用户处理的会话。[session] 是子助手时，[task] 是它所属的任务，否则两者相同。
typedef NeedsYou = ({Computer computer, Session session, Session task, int count});

/// 所有电脑上等用户处理的会话，最近活动的在前。子助手单独列出，不并入上级。
List<NeedsYou> needsYou(Iterable<Computer> computers) {
  final entries = <NeedsYou>[];
  for (final computer in computers) {
    final byId = {for (final session in computer.sessions ?? const <Session>[]) session.id: session};
    Session taskOf(Session session) => switch (byId[session.parentSessionId]) {
      null => session,
      final parent => taskOf(parent),
    };
    for (final session in byId.values) {
      final count = computer.activityOf(session.id)?.waitingCount ?? 0;
      if (count > 0) entries.add((computer: computer, session: session, task: taskOf(session), count: count));
    }
  }
  int activeAt(NeedsYou entry) => entry.computer.activeAt(entry.session);
  return entries..sort((a, b) => activeAt(b).compareTo(activeAt(a)));
}
