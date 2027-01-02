import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

/// 上下文用了多少，[limit] 是上限。
typedef ContextUsage = ({int used, int limit});

extension ContextRatio on ContextUsage {
  double get ratio => used / limit;
}

/// 一个条目。内容变化时只通知显示它的那一行。
typedef Entry = ValueNotifier<SessionItem>;

typedef TurnOutcome = ({String turnId, EndStatus status, TurnError? error, String? reason});

/// 一轮结束后，改动和异常说明跟在这一轮的最后一行下面。
typedef TurnResult = ({String turnId, List<DiffContent> diffs, TurnOutcome? end});

/// 消息流里的一行：单个条目、连续步骤、同轮相邻的回复或这一轮的结果。
class TimelineRow {
  TimelineRow(this.id, this.entries, {this.earlier = false, this.result});

  final String id;
  final List<Entry> entries;
  final TurnResult? result;

  bool get isSteps => entries.isNotEmpty && _groupKind(entries.first.value) == _GroupKind.steps;

  /// 来自打开时没加载的更早内容，因为等用户处理才提到末尾。
  final bool earlier;
}

/// 由最近一段快照、之后的事件和往前翻的页合并出的消息流和轮次状态。
///
/// 合并规则见 `../protocol/docs/events.md` 的“分页”。
class Timeline {
  Timeline(Snapshot snapshot) : _cursor = snapshot.cursor, before = snapshot.before, paged = snapshot.before != null {
    _merge(snapshot);
    final session = snapshot.entities.whereType<Session>().firstOrNull;
    background = session?.background ?? false;
    backgroundTasks = session?.backgroundTasks ?? const [];
    _updatedAt = session?.updatedAt;
    if (session?.topicOf == null) forkedFrom = session?.forkedFrom;
    _isSubagent = session?.parentSessionId != null;
    _assigner = switch (session) {
      Session(:final parentSessionId?) => (sessionId: parentSessionId, peerId: null),
      Session(:final delegatedFrom?) => (sessionId: delegatedFrom.sessionId, peerId: delegatedFrom.peerId),
      _ => null,
    };
    for (final Turn(:id, :runId, :status) in snapshot.entities.whereType<Turn>()) {
      _latestRunId = runId;
      _status = status;
      if (status == ExecutionStatus.running) {
        activeTurnId = id;
      } else {
        lastEnd = _ends[id];
      }
    }
    if (snapshot.usage?.runId == _latestRunId) usage = snapshot.usage;
  }

  /// 这个对话从哪里分出。话题从主对话开出，不算。
  ForkedFrom? forkedFrom;

  /// 派出这个对话的对话，子 Agent 的是它的上级。在另一台电脑上时有 [peerId]，是那台的公钥。
  ({String sessionId, String? peerId})? _assigner;

  /// 是子 Agent 的会话，用户不能发消息。
  bool _isSubagent = false;

  /// 已处理到的事件序号。
  int _cursor;

  /// 取更早一页的位置，为 null 表示已到开头。
  String? before;

  /// 打开时没有取全，要往前翻。
  final bool paged;

  /// 已加载的连续一段。
  var _entries = <String, Entry>{};

  /// 这一段之前、但仍要用到的条目：没结束的，以及被引用的。翻到它所在的页时移进 [_entries]。
  final _outside = <String, Entry>{};

  /// 曾经在 [_outside] 里的条目。等用户处理时一直显示在末尾，翻到它那一页也不移走，免得从眼前消失。
  final _earlier = <String>{};

  /// 内容被电脑截短的条目。
  final _truncated = <String>{};

  /// 接上更早内容时，过程沿用原来的行 ID，文字回复仍独立成行。
  final _rowAnchors = <String>{};
  bool _raisedBeforeFirst = false;
  List<TimelineRow>? _rows;

  /// 正在进行的一轮。
  String? activeTurnId;

  /// 最近结束的一轮的结果。
  TurnOutcome? lastEnd;

  /// 手里各轮的结果，还在进行的没有。
  final _ends = <String, TurnOutcome>{};
  final _remoteRuns = <String, ({String peerId, String runtimeId})>{};
  final _turns = <String, Turn>{};

  ({String peerId, String runtimeId})? remoteOf(String turnId) => _remoteRuns[_turns[turnId]?.runId];

  void _rememberRun(Run run) {
    if (run.peerId case final peerId?) _remoteRuns[run.id] = (peerId: peerId, runtimeId: run.runtimeId);
  }

  final _times = <String, ({int? start, int? end})>{};

  bool hasTurn(String id) => activeTurnId == id || _ends.containsKey(id);

  int? get activeSince => _times[activeTurnId]?.start;

  /// 消息流末尾还没做完的一段步骤，由它显示这一轮正在做什么。返回这一行的 ID。
  String? get liveSteps => switch (rows.lastOrNull) {
    TimelineRow(:final id, entries: [..., Entry(value: ToolItem(:final turnId) || ReasoningItem(:final turnId))])
        when turnId == activeTurnId =>
      id,
    _ => null,
  };

  /// 这一轮最后一个还没结束的条目，派出的任务不算。
  SessionItem? get activeItem => _items
      .where(
        (item) =>
            item.turnId == activeTurnId &&
            switch (item) {
              ToolItem(:final status) ||
              ReasoningItem(:final status) ||
              AgentMessageItem(:final status) ||
              SubagentItem(:final status) ||
              CompactionItem(:final status) => status == ItemStatus.running,
              _ => false,
            },
      )
      .lastOrNull;
  int? endedAt(String id) => _times[id]?.end;

  String? _latestRunId;

  /// 最新运行报告的用量，每次没带的项沿用上次的。费用随运行累计，不按轮拆分，不从更早的分页回填。
  UsageUpdated? usage;

  /// 最新运行的上下文占用，Agent 没报告时为 null。
  ContextUsage? get context => switch (usage) {
    UsageUpdated(:final contextUsedTokens?, :final contextLimitTokens?) when contextLimitTokens > 0 => (
      used: contextUsedTokens,
      limit: contextLimitTokens,
    ),
    _ => null,
  };
  bool get refreshed =>
      _items.whereType<ContextRefreshItem>().any((item) => item.status == ContextRefreshItemStatus.completed);
  num? costOf(String id) => id == (activeTurnId ?? lastEnd?.turnId) ? usage?.costUsd : null;

  int? sentAt(UserMessageItem item) {
    if (item.startedAt != null) return item.startedAt;
    final start = _times[item.turnId]?.start;
    return start != null && _opensTurn(item) ? start : null;
  }

  /// 旧版电脑的摘要没有发言时间，只看已经读到的消息。
  int? get lastUserMessageAt {
    final last = _items
        .whereType<UserMessageItem>()
        .where((item) => item.parentItemId == null && !isIncoming(item))
        .lastOrNull;
    return last == null ? null : sentAt(last);
  }

  /// 电脑重启等情况下可能没有结束时间，不拿当前时间补算。
  Duration? elapsed(String id) => switch (_times[id]) {
    (start: final start?, end: final end?) when end >= start => Duration(milliseconds: end - start),
    _ => null,
  };

  /// 原生后台任务可以跨轮运行，旧版电脑只报告标志。
  bool background = false;
  List<BackgroundTask> backgroundTasks = const [];

  // _items 包含首页窗口之前仍未结束的条目。
  Iterable<DelegationItem> get activeDelegations => _items.whereType<DelegationItem>().where(
    (item) => const {
      DelegationState.queued,
      DelegationState.accepted,
      DelegationState.running,
      DelegationState.awaitingInput,
    }.contains(item.delegation.state),
  );

  /// 最近一轮的状态和它开始或结束的时间，和活动摘要的算法相同。
  ExecutionStatus? _status;
  int? _updatedAt;

  /// 手里的内容正好到 [activity] 说的这一步。摘要和消息流分开推送，先后不定。
  bool matches(ActivitySummary activity) => activity.status == _status && activity.updatedAt == _updatedAt;

  /// 由插件唤醒的轮次和插件 ID。
  final _pluginTurns = <String, String>{};

  String? get suggestionTurnId {
    final end = lastEnd;
    if (activeTurnId != null ||
        end == null ||
        end.status != EndStatus.completed ||
        _pluginTurns.containsKey(end.turnId)) {
      return null;
    }
    return _items.any(isWaiting) ? null : end.turnId;
  }

  /// 这一轮停下来等用户处理审批或提问。派活授权和提问卡不会让这一轮停下。
  bool get waiting => _items.any((item) => item is! DelegationItem && item is! QuestionBatchItem && isWaiting(item));

  /// 等用户回答的提问卡，同时最多一张。
  QuestionBatchItem? get openBatch => _items.whereType<QuestionBatchItem>().where(isWaiting).lastOrNull;

  /// 只关联这句话提交时已看到的本对话提问，排队期间出现的新问题留待处理。
  String? get questionToSkip =>
      openBatch?.id ?? _items.whereType<QuestionItem>().where((q) => q.canSkip == true && isWaiting(q)).firstOrNull?.id;

  /// 手里的全部条目，包括已加载的一段之前的。
  Iterable<SessionItem> get _items => _outside.values.followedBy(_entries.values).map((entry) => entry.value);
  Iterable<SessionItem> get allItems => _items;

  bool get hasUserMessage => _items.any((item) => item is UserMessageItem);
  bool get spoken => before != null || _items.any((item) => item is UserMessageItem || item is AgentMessageItem);

  Entry? entry(String id) => _entries[id] ?? _outside[id];

  SessionItem? item(String id) => entry(id)?.value;

  /// 这条回复还在写。中断的一轮里，没写完的条目可能一直是进行中。
  bool writing(AgentMessageItem item) => item.status == ItemStatus.running && item.turnId == activeTurnId;

  /// 这次工具调用被拒绝了，没有执行。电脑把它记为失败，要看对应的审批才知道。
  bool denied(SessionItem item) => _approvals(item).lastOrNull?.decision == ApprovalDecision.deny;

  Iterable<ApprovalItem> _approvals(SessionItem step) =>
      _items.whereType<ApprovalItem>().where((approval) => approval.parentItemId == step.id);

  /// 这一步在等用户批准，还没有执行。
  bool awaiting(SessionItem step) => _approvals(step).any(isWaiting);

  /// 这一步开始执行的时间，不算等用户批准的时间。
  int? startOf(SessionItem step) => switch (step.startedAt) {
    null => null,
    final startedAt => [startedAt, for (final approval in _approvals(step)) ?approval.endedAt].reduce(max),
  };

  /// 连续几步从什么时候算起：第一步开始的时刻，往后推掉等用户批准的时间。
  int? sinceOf(List<SessionItem> steps) {
    final start = steps.first.startedAt;
    if (start == null) return null;
    var waited = 0;
    // 同时等几个批准时只算一次。
    var until = start;
    for (final step in steps) {
      final from = max(step.startedAt ?? until, until);
      final to = startOf(step) ?? from;
      if (to > from) waited += (until = to) - from;
    }
    return start + waited;
  }

  /// 连续几步到最后一步结束的用时，缺少起止时间时为 null。
  int? elapsedOf(List<SessionItem> steps) {
    final (since, end) = (sinceOf(steps), steps.last.endedAt);
    if (since == null || end == null) return null;
    return steps.map((step) => step.endedAt ?? end).reduce(max) - since;
  }

  /// 手里最早的一条前面还有内容时，不知道它是不是第一条，先不认，翻到上一页就知道。
  /// 不能比较 `Turn.text`，快照里它总是空的。
  bool _opensTurn(UserMessageItem item) =>
      (before == null || _entries.keys.firstOrNull != item.id) &&
      _entries.values.where((entry) => entry.value.turnId == item.turnId).firstOrNull?.value.id == item.id;

  /// 插件唤醒这一轮时写的第一条消息，后续插话不算。
  String? wakeOf(UserMessageItem item) {
    final plugin = _pluginTurns[item.turnId];
    return plugin != null && _opensTurn(item) ? plugin : null;
  }

  /// 这个对话派出的任务。没加载到时为 null。
  DelegationItem? delegation(String id) =>
      _items.whereType<DelegationItem>().where((item) => item.delegation.id == id).firstOrNull;

  /// 这个话题最近一次交回的序号。
  int latestRevision(String topicSessionId) => [
    for (final item in _items)
      if (item is TopicResultItem && item.topicSessionId == topicSessionId) item.revision,
  ].fold(0, max);

  /// 这条消息由派出这个对话的 Agent 写，返回它的对话。派出的任务里，第一句电脑没有另外标明，之后的按来源的会话认；子 Agent 的会话里都是。
  ({String sessionId, String? peerId})? assignerOf(UserMessageItem item) =>
      _isSubagent ||
          (_assigner != null &&
              (item.origin?.sessionId == _assigner!.sessionId ||
                  before == null &&
                      _entries.values.firstWhere((entry) => entry.value is UserMessageItem).value.id == item.id))
      ? _assigner
      : null;

  /// 不是用户说的，而是插件、其他对话或派出的任务发来的。话题的第一句由主对话写。
  bool isIncoming(UserMessageItem item) =>
      item.origin != null || item.replyFrom != null || wakeOf(item) != null || assignerOf(item) != null;

  /// 计划和工具状态会原位变化，概览只监听相关条目。
  Iterable<Entry> get overviewEntries => _outside.values
      .followedBy(_entries.values)
      .where(
        (entry) => switch (entry.value) {
          PlanItem() || ToolItem() || DelegationItem() || SubagentItem() => true,
          _ => false,
        },
      );

  /// 最近一轮里的计划。
  Iterable<Entry> get plans => _outside.values
      .followedBy(_entries.values)
      .where((entry) => entry.value is PlanItem && entry.value.turnId == (activeTurnId ?? lastEnd?.turnId));

  /// 顶栏显示的计划，只看最近一轮，规则和桌面端一致：进行中一直显示，正常结束就收起，出错或中断时没做完的留到下一轮开始。
  PlanItem? get plan {
    final plan = plans.map((entry) => entry.value as PlanItem).where((plan) => plan.steps.isNotEmpty).lastOrNull;
    if (plan == null) return null;
    final end = endOf(plan);
    // 进行中就取消的，是 Agent 自己撤掉的计划。
    final shown = end == null
        ? plan.status != ItemStatus.cancelled
        : end != EndStatus.completed && plan.steps.any((step) => step.status != ItemStatus.completed);
    return shown ? plan : null;
  }

  /// 计划所在的一轮的结果，还在进行时为 null。
  EndStatus? endOf(PlanItem plan) => _ends[plan.turnId]?.status;

  /// 计划的各步。这一轮出错或中断后 Agent 不会再改，正在做的那一步改成这一轮的结果。
  List<PlanStep> stepsOf(PlanItem plan) => switch (endOf(plan)) {
    null || EndStatus.completed => plan.steps,
    final end => [
      for (final step in plan.steps)
        step.status == ItemStatus.running ? PlanStep(text: step.text, status: ItemStatus.fromJson(end.value)) : step,
    ],
  };

  /// 和桌面 pendingRequests 一致，提问卡不阻止整理或续开话题。
  bool get pendingRequests => _items.any((item) => item is! QuestionBatchItem && isWaiting(item));

  /// 子 Agent 原位更新，整理上下文的提醒单独监听这些条目。
  Iterable<Entry> get subagents =>
      _outside.values.followedBy(_entries.values).where((entry) => entry.value is SubagentItem);

  /// 等用户处理的条目，较早的在前。
  Iterable<String> get waitingIds => _items.where(isWaiting).map((item) => item.id);

  /// 审批、它要确认的工具或派活授权被截短了，用户可能只看到末尾，不能允许。
  bool incomplete(SessionItem item) =>
      _truncated.contains(item.id) || (item is ApprovalItem && _truncated.contains(item.parentItemId));

  /// 汇总卡沿用最后一次改动的操作和定位信息。
  final _diffTools = <DiffContent, ToolItem>{};
  ToolItem? toolFor(DiffContent diff) => _diffTools[diff];

  List<TimelineRow> get rows => _rows ??= _group();

  /// 最前面仍可能接上更早步骤的过程行，由分组时的实际边界决定。
  String? get leadingSteps {
    final first = rows.firstOrNull;
    return !_raisedBeforeFirst && first != null && first.isSteps ? first.id : null;
  }

  /// 缓存保留是否到达开头。截掉前面的条目时，起点改为留下的第一条。
  Snapshot recent(Session session, int limit) {
    final items = [
      for (final entry in _entries.values.skip(max(0, _entries.length - limit)))
        switch (entry.value) {
          UserMessageItem item when item.attachments != null => UserMessageItem.fromJson(
            item.toJson()..remove('attachments'),
          ),
          ToolItem item when item.imageVersion != null => ToolItem.fromJson(item.toJson()..remove('imageVersion')),
          final item => item,
        },
    ];
    final ids = {for (final item in items) ?item.turnId, ?activeTurnId};
    final turns = <Turn>[];
    for (final id in ids) {
      final turn = _turns[id];
      if (turn == null) continue;
      final end = _ends[id];
      turns.add(
        end == null || turn.status != ExecutionStatus.running
            ? turn
            : Turn.fromJson({
                ...turn.toJson(),
                'status': end.status.value,
                'endedAt': ?endedAt(id),
                'error': ?end.error?.toJson(),
                'reason': ?end.reason,
              }),
      );
    }
    return Snapshot(
      sessionId: session.id,
      cursor: _cursor,
      before: items.length < _entries.length ? items.first.id : before,
      entities: [session, ...turns],
      items: items,
      truncatedItems: [
        for (final item in items)
          if (_truncated.contains(item.id)) item.id,
      ],
    );
  }

  /// 把更早的一页接在前面。
  void prepend(Snapshot page) {
    if (rows.firstOrNull case final first?) _rowAnchors.add(first.id);
    before = page.before;
    _merge(page);
  }

  /// 用 [newer] 里的新状态更新两边都有的条目，例如在“需要你”里处理完的审批。
  ///
  /// [newer] 有这里没有的新内容，或它的内容被截短时，不算追平，见 [matches]。
  void refresh(Timeline newer) {
    for (final item in newer._items) {
      if (!newer._truncated.contains(item.id)) entry(item.id)?.value = item;
    }
    activeTurnId = newer.activeTurnId;
    lastEnd = newer.lastEnd;
    _latestRunId = newer._latestRunId;
    usage = newer.usage;
    background = newer.background;
    backgroundTasks = newer.backgroundTasks;
    _ends.addAll(newer._ends);
    _pluginTurns.addAll(newer._pluginTurns);
    _remoteRuns.addAll(newer._remoteRuns);
    _turns.addAll(newer._turns);
    _times.addAll(newer._times);
    if (newer._entries.keys.every((id) => _entries.containsKey(id) && !newer._truncated.contains(id))) {
      _status = newer._status;
      _updatedAt = newer._updatedAt;
    }
    _rows = null;
  }

  /// 返回行的增减、轮次状态或等待处理的请求有没有变化。只有条目内容变化时返回 false，由 [Entry] 通知。
  bool apply(SessionEvent event) {
    if (event.seq <= _cursor) return false;
    _cursor = event.seq;
    switch (event) {
      case RunStarted(:final run):
        _rememberRun(run);
        if (run.id == _latestRunId) return false;
        final hadUsage = usage != null;
        usage = null;
        _latestRunId = null;
        return hadUsage;
      case UsageUpdated(:final runId) when runId == _latestRunId:
        final current = usage?.toJson();
        if (event.contextUsedTokens != null) {
          current
            ?..remove('context')
            ..remove('contextReserveTokens')
            ..remove('contextAutoCompactTokens');
        }
        usage = UsageUpdated.fromJson({...?current, ...event.toJson()});
        return true;
      case TurnStarted(:final turn):
        if (turn.runId != _latestRunId) usage = null;
        _latestRunId = turn.runId;
        activeTurnId = turn.id;
        _turns[turn.id] = turn;
        _rows = null;
        _times[turn.id] = (start: turn.startedAt, end: null);
        _status = ExecutionStatus.running;
        _updatedAt = turn.startedAt ?? _updatedAt;
        if (turn.origin?.kind == 'plugin') _pluginTurns[turn.id] = turn.origin!.pluginId;
        return true;
      case TurnEnded(:final turnId, :final status, :final error, :final reason, :final endedAt):
        _status = ExecutionStatus.fromJson(status.value);
        // 电脑中途退出的一轮没有结束时间，摘要的时间也不变。
        _updatedAt = endedAt ?? _updatedAt;
        if (activeTurnId == turnId) activeTurnId = null;
        _rows = null;
        lastEnd = _ends[turnId] = (turnId: turnId, status: status, error: error, reason: reason);
        _times[turnId] = (start: _times[turnId]?.start, end: endedAt);
        return true;
      case SessionCreated(:final session) || SessionUpdated(:final session):
        final changed =
            (session.background ?? false) != background ||
            backgroundTasks.isNotEmpty ||
            session.backgroundTasks != null;
        background = session.background ?? false;
        backgroundTasks = session.backgroundTasks ?? const [];
        _updatedAt = session.updatedAt;
        return changed;
      case ItemAdded(:final item):
        if (entry(item.id) case final entry?) return _update(entry, item);
        _entries[item.id] = Entry(item);
        _rows = null;
        return true;
      case ItemUpdated(:final item):
        _truncated.remove(item.id);
        if (entry(item.id) case final entry?) return _update(entry, item);
        // 不在手里说明它在已加载的一段之前。
        _keepOutside(item.id, Entry(item));
        return true;
      case ItemDelta(:final itemId):
        // 条目类型陌生时没有收到条目，它的增量也跳过。
        final entry = this.entry(itemId);
        if (entry == null) return false;
        try {
          return _update(entry, applyItemDelta(entry.value, event));
        } on ArgumentError catch (error) {
          debugPrint('忽略无效的增量 ${event.sessionId}#${event.seq}: $error');
          return false;
        }
      default:
        return false;
    }
  }

  void _merge(Snapshot page) {
    final truncated = {...?page.truncatedItems};
    Entry take(SessionItem item) {
      final held = entry(item.id);
      if (held == null) {
        if (truncated.contains(item.id)) _truncated.add(item.id);
        return Entry(item);
      }
      // 手里的可能更新，只有已结束的截短内容才换成页里完整的。
      if (_ended(held.value) && !truncated.contains(item.id) && _truncated.remove(item.id)) held.value = item;
      return held;
    }

    _entries = {for (final item in page.items) item.id: take(item), ..._entries};
    for (final item in page.items) {
      _outside.remove(item.id);
    }
    for (final item in page.outsideItems ?? const <SessionItem>[]) {
      final entry = take(item);
      // 审批可能早于它的工具，翻到审批那一页时工具已经在这一段里。
      if (!_entries.containsKey(item.id)) _keepOutside(item.id, entry);
    }
    page.entities.whereType<Run>().forEach(_rememberRun);
    for (final turn in page.entities.whereType<Turn>()) {
      final Turn(:id, :origin, :status, :startedAt, :endedAt) = turn;
      _turns[id] ??= turn;
      // 手里的更新，不用页里的盖掉。
      _times[id] ??= (start: startedAt, end: endedAt);
      if (id != activeTurnId && status != ExecutionStatus.running) {
        _ends[id] ??= (turnId: id, status: EndStatus.fromJson(status.value), error: turn.error, reason: turn.reason);
      }
      if (origin?.kind == 'plugin') _pluginTurns[id] = origin!.pluginId;
    }
    _rows = null;
  }

  void _keepOutside(String id, Entry entry) {
    _outside[id] = entry;
    _earlier.add(id);
    _rows = null;
  }

  bool _update(Entry entry, SessionItem item) {
    final before = entry.value;
    final changed =
        _visible(before) != _visible(item) ||
        item is DelegationItem ||
        _delegateId(before) != _delegateId(item) ||
        _published(before) != _published(item) ||
        isWaiting(before) != isWaiting(item) ||
        _groupKind(before) != _groupKind(item) ||
        (item.turnId != activeTurnId && (_hasChanges(item) || _hasChanges(before) || item is ErrorItem));
    if (changed) _rows = null;
    entry.value = item;
    return changed;
  }

  static bool _ended(SessionItem item) => switch (item.toJson()) {
    {'status': 'pending' || 'running'} => false,
    _ => true,
  };

  static bool _hasChanges(SessionItem item) =>
      item is ToolItem && item.status == ItemStatus.completed && item.content.any((part) => part is DiffContent);

  bool _raised(SessionItem item) => _earlier.contains(item.id) && isWaiting(item);

  /// 刚开始、还没有文字的回复不占行，也不打断连续的步骤。只回答了提问卡的消息也不占行，回答显示在卡上。
  static bool _visible(SessionItem item) => switch (item) {
    AgentMessageItem(:final text) => text.isNotEmpty,
    UserMessageItem(answersTo: AnswersTo(text: null), :final attachments) => attachments?.isNotEmpty ?? false,
    _ => true,
  };

  List<TimelineRow> _group() {
    // 提问已经有自己的卡片，对应的工具不再占一步。MCP 工具执行中途提问时仍要显示工具本身。
    final asked = {
      for (final question in _items.whereType<QuestionItem>())
        if (question.elicitation == null) question.parentItemId,
    };
    final delegated = {for (final item in _items.whereType<DelegationItem>()) item.delegation.id};
    // 发布工具没有稳定的调用 ID。只抵消同一轮已有卡片的成功调用，失败和未匹配调用保留。
    final published = <String, int>{};
    for (final item in _items.whereType<ArtifactItem>()) {
      if (item.turnId case final id?) published.update(id, (n) => n + 1, ifAbsent: () => 1);
    }
    final rows = <TimelineRow>[];
    final tails = <String, int>{};
    _diffTools.clear();
    final edits = <String, List<DiffContent>>{};
    final failures = <String, TurnOutcome>{};
    String? turnId;
    List<Entry>? group;
    _raisedBeforeFirst = false;
    for (final entry in _entries.values) {
      final item = entry.value;
      final raised = _raised(item);
      if (raised) {
        group = null;
        if (rows.isEmpty) _raisedBeforeFirst = true;
      }
      // 只回答了提问卡的消息不占行，但这一轮可能什么都没回就失败了，原因仍要写在这里。
      if (item is UserMessageItem && !raised && !_visible(item)) {
        turnId = item.turnId;
        tails.putIfAbsent(turnId, () => rows.length);
      }
      if (raised || !_visible(item) || asked.contains(item.id) || delegated.contains(_delegateId(item))) continue;
      if (_published(item) && (published[item.turnId] ?? 0) > 0) {
        published[item.turnId!] = published[item.turnId]! - 1;
        continue;
      }
      turnId = item.turnId ?? turnId;
      if (turnId != null && turnId != activeTurnId) {
        if (item is ToolItem && _hasChanges(item)) {
          for (final diff in item.content.whereType<DiffContent>()) {
            (edits[turnId] ??= []).add(diff);
            _diffTools[diff] = item;
          }
        }
        // 同一条报错只在轮末写一次，其他错误条目保留。
        final end = failures[turnId] ?? _ends[turnId];
        if (item is ErrorItem &&
            item.turnId != null &&
            end?.status == EndStatus.failed &&
            (end!.reason ?? item.message) == item.message) {
          failures[turnId] = (turnId: turnId, status: end.status, error: end.error, reason: item.message);
          tails.putIfAbsent(turnId, () => rows.length);
          continue;
        }
      }
      final kind = _groupKind(item);
      final anchored = _rowAnchors.contains(item.id);
      if (anchored && kind == _GroupKind.replies) group = null;
      if (group != null && group.first.value.turnId == item.turnId && _groupKind(group.first.value) == kind) {
        group.add(entry);
        if (anchored) rows.last = TimelineRow(item.id, group);
      } else {
        final row = TimelineRow(item.id, [entry]);
        rows.add(row);
        group = kind == null ? null : row.entries;
      }
      if (turnId != null &&
          (item.turnId != null ||
              (item is! TopicResultItem && item is! HandoffToItem && tails[turnId] == rows.length - 1))) {
        tails[turnId] = rows.length;
      }
    }
    final results = <int, List<TimelineRow>>{};
    for (final MapEntry(key: id, value: at) in tails.entries) {
      if (id == activeTurnId) continue;
      final diffs = edits[id] ?? const <DiffContent>[];
      final end = failures[id] ?? _ends[id];
      if (diffs.isEmpty && (end == null || end.status == EndStatus.completed)) continue;
      (results[at] ??= []).add(TimelineRow('result:$id', const [], result: (turnId: id, diffs: diffs, end: end)));
    }
    return [
      ...?results[0],
      for (final (index, row) in rows.indexed) ...[row, ...?results[index + 1]],
      for (final entry in _outside.values.followedBy(_entries.values))
        if (_raised(entry.value)) TimelineRow(entry.value.id, [entry], earlier: true),
    ];
  }
}

bool _published(SessionItem item) =>
    item is ToolItem &&
    item.status == ItemStatus.completed &&
    (tenonToolName(item) ?? item.title) == 'publish_artifact';

/// Claude 是 mcp__tenon__delegate，Pi 和 Grok 可能是 tenon__delegate，Codex 是 tenon / delegate。
final _tenonTool = RegExp(r'^(?:mcp__tenon__|tenon__|tenon / )([a-z_]+)$');

String? tenonToolName(ToolItem item) => _tenonTool.firstMatch(item.title)?.group(1);

/// 只隐藏已有委派卡片的调用。失败时仍要能查看这次调用的错误。
String? _delegateId(SessionItem item) => switch (item) {
  ToolItem(:final status, rawInput: {'delegationId': final String id})
      when status != ItemStatus.failed && tenonToolName(item) == 'delegate' =>
    id,
  _ => null,
};

/// 用户自己写的话。回答提问卡的内容显示在卡上，这里只取另写的。
String spokenText(UserMessageItem item) => switch (item.answersTo) {
  null => item.text,
  final answersTo => answersTo.text ?? '',
};

/// 等用户处理的审批、提问、提问卡或派活授权。
bool isWaiting(SessionItem item) => switch (item) {
  ApprovalItem(:final status) => status == RequestStatus.pending,
  // 带着 submission 的已经回答，在等 Agent 确认。
  QuestionItem(:final status, :final submission) => status == RequestStatus.pending && submission == null,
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

enum _GroupKind { steps, replies }

_GroupKind? _groupKind(SessionItem item) => switch (item) {
  ToolItem() || ReasoningItem() => _GroupKind.steps,
  AgentMessageItem() => _GroupKind.replies,
  _ => null,
};

/// 改动里的一行，[mark] 为 `+`、`-` 或表示跳过未改动部分的 `@`。[number] 是在新文件里的行号，删掉的是旧文件里的。
typedef DiffLine = ({String mark, String text, int? number});

/// 协议的 hunk 只有改动行。没有 hunk 时把新旧全文各当成一段。
List<DiffLine> diffLines(DiffContent diff) {
  List<String> split(String? text) =>
      text == null || text.isEmpty ? const [] : text.replaceFirst(RegExp(r'\n$'), '').split('\n');
  final hunks = diff.hunks.isNotEmpty
      ? diff.hunks
      : [DiffHunk(oldStart: 1, newStart: 1, oldText: diff.oldText ?? '', newText: diff.newText ?? '')];
  return [
    for (final (index, hunk) in hunks.indexed) ...[
      if (index > 0) (mark: '@', text: '@@ -${hunk.oldStart} +${hunk.newStart} @@', number: null),
      for (final (index, text) in split(hunk.oldText).indexed) (mark: '-', text: text, number: hunk.oldStart + index),
      for (final (index, text) in split(hunk.newText).indexed) (mark: '+', text: text, number: hunk.newStart + index),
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
