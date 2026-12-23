import 'dart:math';

import 'package:tenon_protocol/tenon_protocol.dart';

enum SessionStatus { notStarted, running, waiting, completed, failed, cancelled }

/// 会话列表需要的运行状态，从快照和事件得出，不保留对话内容。
class SessionActivity {
  String? _runningTurnId;
  EndStatus? _lastEnd;
  final _waiting = <String>{};

  /// 最近一轮开始或结束的时间。轮次起止不触发列表更新，要从事件里取。
  int activeAt = 0;

  SessionStatus get status {
    if (_waiting.isNotEmpty) return SessionStatus.waiting;
    if (_runningTurnId != null) return SessionStatus.running;
    return switch (_lastEnd) {
      null => SessionStatus.notStarted,
      EndStatus.completed => SessionStatus.completed,
      EndStatus.failed => SessionStatus.failed,
      EndStatus.cancelled => SessionStatus.cancelled,
    };
  }

  void restore(Snapshot snapshot) {
    _runningTurnId = null;
    _lastEnd = null;
    _waiting.clear();
    for (final turn in snapshot.entities.whereType<Turn>()) {
      switch (turn.status) {
        case ExecutionStatus.running:
          _runningTurnId = turn.id;
        case ExecutionStatus.completed:
          _lastEnd = EndStatus.completed;
        case ExecutionStatus.failed:
          _lastEnd = EndStatus.failed;
        case ExecutionStatus.cancelled:
          _lastEnd = EndStatus.cancelled;
      }
      _touch(turn.endedAt ?? turn.startedAt);
    }
    snapshot.items.forEach(_put);
  }

  void apply(SessionEvent event) {
    switch (event) {
      case TurnStarted(:final turn):
        _runningTurnId = turn.id;
        _touch(turn.startedAt);
      case TurnEnded(:final turnId, :final status, :final endedAt):
        if (_runningTurnId == turnId) _runningTurnId = null;
        _lastEnd = status;
        _touch(endedAt);
      case ItemAdded(:final item) || ItemUpdated(:final item):
        _put(item);
      default:
        break;
    }
  }

  void _touch(int? at) => activeAt = max(activeAt, at ?? 0);

  void _put(SessionItem item) {
    final waiting = switch (item) {
      ApprovalItem(:final status) || QuestionItem(:final status) => status == RequestStatus.pending,
      DelegationItem(:final delegation) =>
        delegation.state == DelegationState.queued &&
            delegation.permissionRequest != null &&
            delegation.permissionRequest!.decision == null,
      _ => false,
    };
    waiting ? _waiting.add(item.id) : _waiting.remove(item.id);
  }
}
