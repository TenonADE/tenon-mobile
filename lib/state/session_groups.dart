import 'dart:math';

import 'package:tenon_protocol/tenon_protocol.dart';

import 'computer.dart';

typedef SessionRow = ({Computer computer, Session session, int depth});

enum SessionGroupKind { pinned, project, other, noProject }

class SessionGroup {
  SessionGroup(this.kind, {this.computer, this.name});

  final SessionGroupKind kind;
  final Computer? computer;

  /// 项目名，只有 [SessionGroupKind.project] 有。
  final String? name;
  final rows = <SessionRow>[];
}

/// 置顶在最前，其余按电脑和项目分组。子任务跟在上级后面，每层按最近活动排序。
List<SessionGroup> groupSessions(Iterable<Computer> computers) {
  final pinned = SessionGroup(SessionGroupKind.pinned);
  final groups = [pinned];
  for (final computer in computers) {
    // 助手内部步骤是只读的子会话，不单独列出。
    final sessions = [
      for (final session in computer.sessions ?? const <Session>[])
        if (session.kind == SessionKind.main) session,
    ];
    final ids = {for (final session in sessions) session.id};
    final children = <String?, List<Session>>{};
    for (final session in sessions) {
      final parent = session.delegatedFrom?.sessionId ?? session.topicOf;
      (children[ids.contains(parent) ? parent : null] ??= []).add(session);
    }
    int latest(Session session) => (children[session.id] ?? const []).map(latest).fold(computer.activeAt(session), max);
    void add(SessionGroup group, Session session, int depth) {
      group.rows.add((computer: computer, session: session, depth: depth));
      for (final child in _byRecent(children[session.id], latest)) {
        add(group, child, depth + 1);
      }
    }

    final projects = {
      for (final project in computer.projects)
        if (project.kind != ProjectKind.scratch)
          project.id: SessionGroup(SessionGroupKind.project, computer: computer, name: project.name),
    };
    final other = SessionGroup(SessionGroupKind.other, computer: computer);
    final noProject = SessionGroup(SessionGroupKind.noProject, computer: computer);
    final scratch = {
      for (final project in computer.projects)
        if (project.kind == ProjectKind.scratch) project.id,
    };
    for (final session in _byRecent(children[null], latest)) {
      final group = session.pinned ?? false
          ? pinned
          : projects[session.projectId] ?? (scratch.contains(session.projectId) ? noProject : other);
      add(group, session, 0);
    }
    groups.addAll([...projects.values, other, noProject]);
  }
  return groups.where((group) => group.rows.isNotEmpty).toList();
}

List<Session> _byRecent(List<Session>? sessions, int Function(Session) latest) =>
    [...?sessions]..sort((a, b) => latest(b).compareTo(latest(a)));
