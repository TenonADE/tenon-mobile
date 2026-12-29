import 'package:tenon_protocol/tenon_protocol.dart';

/// 测试用的会话 `s` 里的数据。
Turn turn(String id, ExecutionStatus status) => Turn(
  id: id,
  runId: 'r',
  text: '',
  config: SessionConfig.fromJson(const <String, Object?>{'permissionMode': 'auto', 'planMode': false}),
  status: status,
);

Snapshot snapshot(
  int cursor,
  List<SessionItem> items, {
  String? running,
  String? before,
  List<SessionItem>? outside,
  List<String>? truncated,
}) => Snapshot(
  sessionId: 's',
  cursor: cursor,
  entities: [if (running != null) turn(running, ExecutionStatus.running)],
  items: items,
  before: before,
  outsideItems: outside,
  truncatedItems: truncated,
);

/// 会话 `s` 的一次模型请求。
UsageRecord usageRecord({
  int at = 1,
  int input = 0,
  int? read,
  int? write,
  int? output,
  int? took,
  int? first,
  int? calls,
  bool? subagent,
  String? model,
  String turnId = 't',
}) => UsageRecord(
  sessionId: 's',
  runtimeId: 'r',
  runId: 'r',
  turnId: turnId,
  request: UsageRequest(
    at: at,
    model: model,
    inputTokens: input,
    cacheReadTokens: read,
    cacheWriteTokens: write,
    outputTokens: output,
    durationMs: took,
    firstTokenMs: first,
    calls: calls,
    subagent: subagent,
  ),
);

ApprovalItem approval(String id, {String tool = 'tool', bool pending = true}) => ApprovalItem.fromJson({
  'type': 'approval',
  'id': id,
  'turnId': 't',
  'parentItemId': tool,
  'status': pending ? 'pending' : 'answered',
  'prompt': '要继续吗 $id',
  'options': ['allowOnce', 'allowSession', 'allowAlways', 'deny'],
  if (!pending) 'decision': 'deny',
});

UserMessageItem user(String id, String text, {String turnId = 't'}) =>
    UserMessageItem(id: id, turnId: turnId, status: 'completed', text: text);

AgentMessageItem agent(String id, String text, {ItemStatus status = ItemStatus.running, String turnId = 't'}) =>
    AgentMessageItem(id: id, turnId: turnId, status: status, text: text);

ToolItem command(String id, String command, {ItemStatus status = ItemStatus.completed, String? output, String? cwd}) =>
    ToolItem(
      id: id,
      turnId: 't',
      status: status,
      kind: ToolKind.execute,
      title: command,
      rawInput: null,
      locations: const [],
      content: const [],
      command: command,
      cwd: cwd,
      output: output,
    );

/// Agent 报的计划，[steps] 是每步的文字和状态。
PlanItem plan(
  String id,
  Map<String, ItemStatus> steps, {
  String turnId = 't',
  ItemStatus status = ItemStatus.running,
}) => PlanItem(
  id: id,
  turnId: turnId,
  status: status,
  steps: [for (final MapEntry(:key, :value) in steps.entries) PlanStep(text: key, status: value)],
);

/// 两题的提问卡，每题两个选项。
QuestionBatchItem batch(
  String id, {
  QuestionBatchItemStatus status = QuestionBatchItemStatus.pending,
  List<BatchResult>? results,
}) => QuestionBatchItem(
  id: id,
  turnId: 't',
  status: status,
  questions: const [
    BatchQuestion(
      question: '哪种格式？',
      title: '格式',
      options: [
        BatchOption(label: 'CSV', description: '能直接打开'),
        BatchOption(label: 'JSON', description: '方便程序读'),
      ],
    ),
    BatchQuestion(
      question: '谁可以导出？',
      title: '谁能导出',
      options: [
        BatchOption(label: '管理员', description: '先收紧'),
        BatchOption(label: '所有人', description: '不用申请'),
      ],
    ),
  ],
  results: results,
);

ItemUpdated updated(int seq, SessionItem item) => ItemUpdated(sessionId: 's', seq: seq, item: item);

ItemAdded added(int seq, SessionItem item) => ItemAdded(sessionId: 's', seq: seq, item: item);

ItemDelta delta(int seq, String itemId, String text, {ItemDeltaField field = ItemDeltaField.text}) =>
    ItemDelta(sessionId: 's', seq: seq, itemId: itemId, field: field, delta: text);

TurnStarted started(int seq, String id) =>
    TurnStarted(sessionId: 's', seq: seq, turn: turn(id, ExecutionStatus.running));

TurnEnded ended(int seq, String id, {EndStatus status = EndStatus.completed, int? at}) =>
    TurnEnded(sessionId: 's', seq: seq, turnId: id, status: status, endedAt: at);

/// 对话 `s` 派出的任务 `d`。
DelegationItem delegation({String state = 'running', int revision = 1, String turnId = 't', bool? cancelPending}) =>
    DelegationItem.fromJson({
      'type': 'delegation',
      'id': 'work',
      'turnId': turnId,
      'status': 'running',
      'task': '跑测试',
      'notification': 'after_turn',
      'delegation': {
        'type': 'Delegation',
        'id': 'd',
        'rootSessionId': 's',
        'parentSessionId': 's',
        'depth': 1,
        'deviceId': 'x',
        'runtimeId': 'r',
        'projectId': 'p',
        'state': state,
        'revision': revision,
        'cancelPending': ?cancelPending,
      },
    });
