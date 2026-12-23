import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

/// 一个条目。内容变化时只通知显示它的那一行。
typedef Entry = ValueNotifier<SessionItem>;

/// 消息流里的一行：一个条目，或者连续的思考和工具调用。
class TimelineRow {
  TimelineRow(this.id, this.entries);

  final String id;
  final List<Entry> entries;
}

/// 由快照和事件合并出的消息流和轮次状态。
class Timeline {
  Timeline(Snapshot snapshot) : _cursor = snapshot.cursor {
    for (final item in snapshot.items) {
      _add(item);
    }
    for (final turn in snapshot.entities.whereType<Turn>()) {
      if (turn.origin?.kind == 'plugin') pluginTurns[turn.id] = turn.origin!.pluginId;
      switch (turn.status) {
        case ExecutionStatus.running:
          activeTurnId = turn.id;
        case ExecutionStatus.completed:
          lastEnd = (status: EndStatus.completed, error: null, reason: null);
        case ExecutionStatus.failed:
          lastEnd = (status: EndStatus.failed, error: turn.error, reason: turn.reason);
        case ExecutionStatus.cancelled:
          lastEnd = (status: EndStatus.cancelled, error: null, reason: null);
      }
    }
  }

  Timeline.empty() : _cursor = 0;

  /// 已处理到的事件序号。
  int _cursor;
  final _entries = <String, Entry>{};
  List<TimelineRow>? _rows;

  /// 正在进行的一轮。
  String? activeTurnId;

  /// 最近结束的一轮的结果。
  ({EndStatus status, TurnError? error, String? reason})? lastEnd;

  /// 由插件唤醒的轮次和插件 ID，这些轮次开头的消息不是用户说的。
  final pluginTurns = <String, String>{};

  /// 这一轮停下来等用户处理审批或提问。派活授权和提问卡不会让这一轮停下。
  bool get waiting => _entries.values.any(
    (entry) => entry.value is! DelegationItem && entry.value is! QuestionBatchItem && isWaiting(entry.value),
  );

  /// 等用户回答的提问卡，同时最多一张。
  QuestionBatchItem? get openBatch =>
      _entries.values.map((entry) => entry.value).whereType<QuestionBatchItem>().where(isWaiting).lastOrNull;

  Entry? entry(String id) => _entries[id];

  SessionItem? item(String id) => entry(id)?.value;

  /// 这次工具调用被拒绝了，没有执行。电脑把它记为失败，要看对应的审批才知道。
  bool denied(SessionItem item) =>
      _entries.values
          .map((entry) => entry.value)
          .whereType<ApprovalItem>()
          .where((approval) => approval.parentItemId == item.id)
          .lastOrNull
          ?.decision ==
      ApprovalDecision.deny;

  List<TimelineRow> get rows => _rows ??= _group();

  /// 返回行的增减、轮次状态或等待处理的请求有没有变化。只有条目内容变化时返回 false，由 [Entry] 通知。
  bool apply(SessionEvent event) {
    if (event.seq <= _cursor) return false;
    _cursor = event.seq;
    switch (event) {
      case TurnStarted(:final turn):
        activeTurnId = turn.id;
        if (turn.origin?.kind == 'plugin') pluginTurns[turn.id] = turn.origin!.pluginId;
        return true;
      case TurnEnded(:final turnId, :final status, :final error, :final reason):
        if (activeTurnId == turnId) activeTurnId = null;
        lastEnd = (status: status, error: error, reason: reason);
        return true;
      case ItemAdded(:final item) || ItemUpdated(:final item):
        return _put(item);
      case ItemDelta(:final itemId):
        // 条目类型陌生时没有收到条目，它的增量也跳过。
        final entry = _entries[itemId];
        if (entry == null) return false;
        try {
          return _put(applyItemDelta(entry.value, event));
        } on ArgumentError catch (error) {
          debugPrint('忽略无效的增量 ${event.sessionId}#${event.seq}: $error');
          return false;
        }
      default:
        return false;
    }
  }

  void _add(SessionItem item) {
    _entries[item.id] = Entry(item);
    _rows = null;
  }

  bool _put(SessionItem item) {
    final entry = _entries[item.id];
    if (entry == null) {
      _add(item);
      return true;
    }
    final before = entry.value;
    final changed = _visible(before) != _visible(item);
    if (changed) _rows = null;
    entry.value = item;
    return changed || isWaiting(before) != isWaiting(item);
  }

  /// 刚开始、还没有文字的回复不占行，也不打断连续的步骤。只回答了提问卡的消息也不占行，回答显示在卡上。
  static bool _visible(SessionItem item) => switch (item) {
    AgentMessageItem(:final text) => text.isNotEmpty,
    UserMessageItem(answersTo: AnswersTo(text: null), :final attachments) => attachments?.isNotEmpty ?? false,
    _ => true,
  };

  List<TimelineRow> _group() {
    final rows = <TimelineRow>[];
    for (final entry in _entries.values) {
      final item = entry.value;
      if (!_visible(item)) continue;
      final last = rows.lastOrNull?.entries;
      if (isStep(item) && last != null && isStep(last.first.value) && last.first.value.turnId == item.turnId) {
        last.add(entry);
      } else {
        rows.add(TimelineRow(item.id, [entry]));
      }
    }
    return rows;
  }
}

/// 用户自己写的话。回答提问卡的内容显示在卡上，这里只取另写的。
String spokenText(UserMessageItem item) => switch (item.answersTo) {
  null => item.text,
  final answersTo => answersTo.text ?? '',
};

/// 等用户处理的审批、提问、提问卡或派活授权。
bool isWaiting(SessionItem item) => switch (item) {
  ApprovalItem(:final status) || QuestionItem(:final status) => status == RequestStatus.pending,
  QuestionBatchItem(:final status) => status == QuestionBatchItemStatus.pending,
  DelegationItem(
    delegation: Delegation(
      state: DelegationState.queued,
      permissionRequest: DelegationPermissionRequest(decision: null),
    ),
  ) =>
    true,
  _ => false,
};

bool isStep(SessionItem item) => item is ToolItem || item is ReasoningItem;

/// 改动里的一行，[mark] 为 `+`、`-` 或表示跳过未改动部分的 `@`。
typedef DiffLine = ({String mark, String text});

/// 协议的 hunk 只有改动行。没有 hunk 时把新旧全文各当成一段。
List<DiffLine> diffLines(DiffContent diff) {
  List<String> split(String? text) =>
      text == null || text.isEmpty ? const [] : text.replaceFirst(RegExp(r'\n$'), '').split('\n');
  final hunks = diff.hunks.isNotEmpty
      ? diff.hunks
      : [DiffHunk(oldStart: 1, newStart: 1, oldText: diff.oldText ?? '', newText: diff.newText ?? '')];
  return [
    for (final (index, hunk) in hunks.indexed) ...[
      if (index > 0) (mark: '@', text: '@@ -${hunk.oldStart} +${hunk.newStart} @@'),
      for (final text in split(hunk.oldText)) (mark: '-', text: text),
      for (final text in split(hunk.newText)) (mark: '+', text: text),
    ],
  ];
}

/// 只留末尾约 [limit] 个字符。很长的输出一次排版会卡住界面。
String tail(String text, int limit) {
  if (text.length <= limit) return text;
  var start = text.length - limit;
  // 不从一个字符的中间切开。
  if (text.codeUnitAt(start) & 0xfc00 == 0xdc00) start++;
  return text.substring(start);
}
