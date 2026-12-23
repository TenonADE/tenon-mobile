import 'package:tenon_protocol/tenon_protocol.dart';

/// 测试用的会话 `s` 里的数据。
Turn turn(String id, ExecutionStatus status) => Turn(
  id: id,
  runId: 'r',
  text: '',
  config: SessionConfig.fromJson(const <String, Object?>{'permissionMode': 'auto', 'planMode': false}),
  status: status,
);

Snapshot snapshot(int cursor, List<SessionItem> items, {String? running}) => Snapshot(
  sessionId: 's',
  cursor: cursor,
  entities: [if (running != null) turn(running, ExecutionStatus.running)],
  items: items,
);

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

ItemAdded added(int seq, SessionItem item) => ItemAdded(sessionId: 's', seq: seq, item: item);

ItemDelta delta(int seq, String itemId, String text, {ItemDeltaField field = ItemDeltaField.text}) =>
    ItemDelta(sessionId: 's', seq: seq, itemId: itemId, field: field, delta: text);

TurnStarted started(int seq, String id) =>
    TurnStarted(sessionId: 's', seq: seq, turn: turn(id, ExecutionStatus.running));

TurnEnded ended(int seq, String id, {EndStatus status = EndStatus.completed}) =>
    TurnEnded(sessionId: 's', seq: seq, turnId: id, status: status);
