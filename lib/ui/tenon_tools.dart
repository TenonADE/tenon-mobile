part of 'step_rows.dart';

/// Tenon 自己的工具在界面上的说法，已经是完整的动作。同一个工具能做几件事时按 op 区分，其他工具返回 null。
String? _tenonLabel(Strings strings, SessionItem step) {
  if (step is! ToolItem) return null;
  if (step.title == 'wait_agent') return strings.waitAgent;
  final name = tenonToolName(step);
  if (name == null) return null;
  if ((name, step.rawInput) case ('session_reference', {'text': String()})) return strings.toolReply;
  final byOp = switch (step.rawInput) {
    {'op': final String op} => strings.tenonTool('${name}__$op'),
    _ => '',
  };
  final label = byOp.isEmpty ? strings.tenonTool(name) : byOp;
  return label.isEmpty ? null : label;
}

/// sections 为 null 时沿用原文，空列表表示只有标题。
class _ToolView {
  const _ToolView([this.detail, this.sections = const [], this.jump]);

  final String? detail;
  final List<Widget>? sections;
  final VoidCallback? jump;
}

String _stepTitle(Strings strings, SessionItem step, _ToolView? view) {
  final label = stepDetail(strings, step);
  final detail = view?.detail;
  return detail == null || detail.isEmpty ? label : '$label $detail';
}

typedef _Json = Map<String, Object?>;

String? _string(Object? value) => value is String && value.isNotEmpty ? value : null;

final _uuid = RegExp(r'[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}', caseSensitive: false);

/// 标题和错误里有时也带着内部编号。
String? _name(Object? value) => _string(_string(value)?.replaceAll(_uuid, '').trim());

String _join(List<String?> parts) => parts.nonNulls.where((part) => part.isNotEmpty).join(' · ');

List<String>? _lines(Object? value) =>
    value is List && value.every((line) => line is String) ? value.cast<String>() : null;

// 条目更新时会换对象。保留解析结果，避免每次重建都要重读数万字的 Agent 列表。
final _decoded = Expando<(Object?,)>();

Object? _decode(String raw) {
  try {
    final Object? value = jsonDecode(raw);
    if (value case {'type': 'PluginToolResult', 'text': final String text}) return jsonDecode(text);
    return value;
  } on FormatException {
    return null;
  }
}

/// 记账和话题交回时写的任务。格式不对的不显示。
List<TopicTask> _tasks(Object? value) => [
  if (value is List)
    for (final task in value)
      if (task case {'title': final String title, 'request': final String request})
        TopicTask(title: title, request: request, decision: _string(task['decision'])),
];

typedef _Chat = ({Computer computer, Session session});

/// 委派编号只在发起它的对话里有效。标题和入口按当前对话列表查，不随工具结果缓存。
({String? title, _Chat? chat}) _chatOf(
  BuildContext context,
  Timeline timeline, {
  String? sessionId,
  String? delegationId,
  String? parentSessionId,
}) {
  final scope = SessionScope.maybeOf(context);
  final local = parentSessionId == null || parentSessionId == RequestScope.of(context).conversation.sessionId;
  final card = delegationId != null && local ? timeline.delegation(delegationId) : null;
  final id = card?.delegation.childSessionId ?? sessionId;
  final chat = id == null ? null : scope?.computer.find(id);
  return (title: _name(chat?.session.title) ?? (card == null ? null : _name(firstLine(card.task))), chat: chat);
}

_ToolView? _tenonView(BuildContext context, SessionItem item, Timeline timeline) {
  if (item is! ToolItem) return null;
  final name = tenonToolName(item);
  final strings = Strings.of(context);
  if (name == null || _tenonLabel(strings, item) == null) return null;
  final input = item.rawInput is _Json ? item.rawInput as _Json : const <String, Object?>{};
  final op = input['op'];
  final output = item.content.whereType<MarkdownContent>().firstOrNull?.text;
  final raw = item.outputTruncated == true ? null : _string(output) ?? _string(item.output);
  final result = raw == null ? null : (_decoded[item] ??= (_decode(raw),)).$1;
  final data = result is _Json ? result : const <String, Object?>{};
  final done = item.status == ItemStatus.completed;
  final submitted = done && (raw == null || data['type'] == 'Ok');
  final send = name == 'send_message' || (name == 'session_reference' && input['text'] is String);
  final query = _name(name == 'memory_search' ? input['keyword'] : input['query']);
  final term = query == null ? null : '“$query”';
  final empty = term == null ? strings.toolEmpty : strings.toolNoMatch;
  final colors = context.colors;
  Widget text(String value) => SelectableText(value, style: context.sizes.body(colors.textBody));
  Widget heading(String label) => Text(label, style: context.sizes.meta(colors.textSecondary));
  _ToolView body(String? detail, List<Widget> parts) =>
      _ToolView(parts.isEmpty ? _join([detail, strings.toolEmpty]) : detail, parts);

  if (item.status == ItemStatus.failed) {
    final failure = send ? strings.toolUnsent : strings.toolFailed;
    if (data['message'] is! String) return _ToolView(failure, null);
    return _ToolView(failure, [if (_name(data['message']) case final message?) text(message)]);
  }
  switch (name) {
    case 'memory_item':
      final id = _string(input['id']);
      if (id == null) return null;
      if (!done) return _ToolView(id);
      if (op == 'delete' && (raw == null || data['op'] == op)) return _ToolView(id);
      final write = op == 'create' || op == 'update';
      if (write && raw != null && data['op'] != op) return null;
      final content = write
          ? input['content']
          : op == 'read'
          ? data['content']
          : null;
      if (content is! String) return _ToolView(id, null);
      return body(id, [if (content.isNotEmpty) text(content)]);
    case 'send_message':
    case 'read_session':
    case 'read_history':
    case 'session_reference':
    case 'cancel':
      final session = SessionScope.maybeOf(context)?.session;
      final delegationId = _string(input['delegationId']);
      final sessionId =
          _string(input['sessionId']) ??
          switch (name) {
            'read_history' => _string(data['sessionId']) ?? session?.id,
            'read_session' when delegationId == null => session?.topicOf,
            _ => null,
          };
      final (:title, :chat) = _chatOf(context, timeline, sessionId: sessionId, delegationId: delegationId);
      if (!done) return _ToolView(_join([title, term]));
      if (name == 'cancel') return _ToolView(title, submitted ? const [] : null);
      if (send) {
        final message = input['text'];
        if ((!submitted && data['type'] != 'Turn') || message is! String) return _ToolView(title, null);
        return body(title, [if (message.isNotEmpty) text(message)]);
      }
      final page = data['items'] ?? data['messages'];
      if (raw != null && (page is! List || page.any((entry) => entry is! _Json))) return null;
      return _ToolView(
        _join([title, term, if (page is List && page.isEmpty) empty]),
        const [],
        chat == null ? null : () => SessionPage.open(context, chat.computer, chat.session),
      );
    case 'submit_result':
    case 'submit_topic':
      final topic = name == 'submit_topic';
      if (topic &&
          done &&
          timeline.rows.any((row) {
            final entry = row.entries.firstOrNull?.value;
            return entry is TopicResultItem &&
                entry.turnId == item.turnId &&
                entry.topicSessionId == RequestScope.of(context).conversation.sessionId;
          })) {
        return const _ToolView();
      }
      final outcome = input['outcome'];
      final status = switch (outcome) {
        'done' => strings.itemStatus('completed'),
        'partial' || 'blocked' => strings.resultOutcome('$outcome'),
        _ => null,
      };
      final summary = input[topic ? 'conclusion' : 'summary'];
      if (!submitted || summary is! String || (!topic && status == null)) return _ToolView(status, null);
      final evidence = _lines(input['evidence']);
      final basis = evidence != null && evidence.isNotEmpty ? evidence.join('\n') : _string(input['noEvidenceReason']);
      final issues = _lines(input['openIssues']);
      final tasks = _tasks(input['tasks']);
      final files = _lines(input['files']);
      return body(status, [
        if (summary.isNotEmpty) text(summary),
        if (topic && basis != null) ...[heading(strings.toolEvidence), text(basis)],
        if (issues != null && issues.isNotEmpty) OpenIssues(issues),
        if (tasks.isNotEmpty) NextTasks(tasks),
        if (_string(input['decision']) case final decision?) ...[
          heading(strings.resultDecision),
          NeedsDecision(decision),
        ],
        if (topic && files != null && files.isNotEmpty) ...[heading(strings.composerFile), text(files.join('\n'))],
      ]);
    case 'task' when op != 'list':
      if (op == 'add') {
        final tasks = _tasks(input['tasks']);
        final titles = [for (final task in tasks) ?_name(task.title)].join(strings.domoSep);
        return _ToolView(titles, done ? [if (tasks.isNotEmpty) NextTasks(tasks)] : null);
      }
      // upsert 是旧版本的操作，历史记录里还有。
      if (!const {'update', 'close', 'cancel', 'upsert'}.contains(op)) return null;
      final title = _name(data['title']) ?? _name(input['title']) ?? _name(input['request']);
      if (!done || (raw != null && data['title'] is! String)) return _ToolView(title, null);
      final request = _string(data['request'] ?? input['request']);
      final decision = _string(data['decision'] ?? input['decision']);
      if (title == null && request == null && decision == null) return const _ToolView();
      return body(title, [
        if (request != null) text(request),
        if (decision != null) ...[heading(strings.resultDecision), NeedsDecision(decision)],
      ]);
    case 'approve':
    case 'escalate':
      return _ToolView(_name(input['reason']), submitted ? const [] : null);
    case 'propose_topics':
    case 'ask_questions':
      return submitted ? const _ToolView() : null;
    case 'delegate':
      return _ToolView(_name(input['task']), data['type'] == 'Delegation' ? const [] : null);
  }
  if (raw == null) return _ToolView(term);
  final list = _toolRows(strings, name, result, data);
  if (list == null) return null;
  final (:rows, :available) = list;
  if (rows.isEmpty) return _ToolView(_join([term, empty]));
  final count = available == null ? strings.toolCount(rows.length) : strings.toolAvailable(available);
  return _ToolView(_join([term, count]), [_ToolList(item.id, rows, timeline)]);
}

class _ToolRow {
  const _ToolRow(this.title, this.note, {this.sessionId, this.delegationId, this.parentSessionId, this.peerId});

  final String? title;
  final String? note;
  final String? sessionId;
  final String? delegationId;
  final String? parentSessionId;
  final String? peerId;
}

/// 有一条认不出就保留整份原文，避免漏掉条目或算错数量。
({List<_ToolRow> rows, int? available})? _toolRows(Strings strings, String name, Object? result, _Json data) {
  final entries = switch (name) {
    'memory_list' || 'memory_search' || 'list_projects' => result,
    'list_sessions' => data['sessions'],
    'task' => data['tasks'] ?? data['versions'],
    'get_delegation_tree' => data['delegations'],
    'list_runtimes' => data['targets'] ?? data['runtimes'],
    _ => null,
  };
  if (entries is! List) return null;
  final rows = <_ToolRow>[];
  var ready = 0;
  for (final entry in entries) {
    if (entry is! _Json) return null;
    final id = _string(entry['id']);
    final title = _name(entry['title']);
    switch (name) {
      case 'memory_list':
      case 'memory_search':
        final body = name == 'memory_list' ? entry['content'] : _lines(entry['lines'])?.join('\n');
        if (id == null || body is! String) return null;
        rows.add(_ToolRow(id, body));
      case 'list_projects':
        final project = _name(entry['name']);
        if (_string(entry['name']) == null) return null;
        final unavailable = entry['unavailable'];
        final note = switch (unavailable) {
          'offline' => strings.statusOffline,
          'removed' => strings.toolProjectRemoved,
          'revoked' => strings.toolProjectRevoked,
          'unsupported' => strings.toolProjectUnsupported,
          _ => null,
        };
        if (unavailable != null && note == null) return null;
        rows.add(_ToolRow(project, _join([_name(entry['computer']), note])));
      case 'list_sessions':
        if (id == null || (entry.containsKey('title') && entry['title'] is! String)) return null;
        final status = switch (entry) {
          {'archived': true} => strings.archivedTasks,
          _ when data['readOnly'] == true || entry['readOnly'] == true => strings.toolReadOnly,
          {'background': true} => strings.chatLinkStatus('background'),
          _ => null,
        };
        rows.add(_ToolRow(title, status, sessionId: id));
      case 'task':
        if (_string(entry['title']) == null || (entry.containsKey('closed') && entry['closed'] is! bool)) return null;
        rows.add(_ToolRow(title, entry['closed'] == true ? strings.toolClosed : strings.toolOpen));
      case 'get_delegation_tree':
        final state = entry['state'];
        if (id == null || state is! String || !DelegationState.values.any((value) => value.value == state)) return null;
        rows.add(
          _ToolRow(
            title,
            strings.delegationStatus(state),
            sessionId: _string(entry['childSessionId']),
            delegationId: id,
            parentSessionId: _string(entry['parentSessionId']),
          ),
        );
      case 'list_runtimes':
        final runtime = data['targets'] == null ? entry : entry['runtime'];
        if (runtime is! _Json) return null;
        final harness = _name(runtime['harness']);
        final status = RuntimeDiscoveryStatus.values
            .where((s) => s.value == (runtime['discoveryStatus'] ?? 'ready'))
            .firstOrNull;
        if (harness == null || status == null) return null;
        final readOnly = entry['access'] == 'read-only';
        if (status == RuntimeDiscoveryStatus.ready && !readOnly) ready++;
        final peerId = _string(entry['peerId']);
        final peers = data['peers'];
        final peer = peerId != null && peers is List
            ? peers.whereType<_Json>().where((p) => p['peerId'] == peerId).firstOrNull
            : null;
        final computer = _name(peer?['name']);
        final usage = <String>[];
        if (runtime['quota'] case {'windows': final List windows}) {
          for (final window in windows.whereType<_Json>()) {
            final amount = switch (window) {
              {'usedRatio': final num ratio} when ratio.isFinite => strings.quotaUsed((ratio * 100).round()),
              {'remaining': final num left} => strings.quotaRemaining(formatQuotaAmount(left, _string(window['unit']))),
              _ => null,
            };
            if (amount == null) continue;
            final label = _name(window['label']);
            final span = switch (window['durationMinutes']) {
              300 => label?.replaceFirst(RegExp(r'\b5 hours\b', caseSensitive: false), strings.quotaHours(5)),
              10080 => label?.replaceFirst(RegExp(r'\bweekly\b', caseSensitive: false), strings.quotaDays(7)),
              _ => label,
            };
            usage.add([?span, amount].join(' '));
          }
        }
        rows.add(
          _ToolRow(
            capitalize(harness),
            _join([
              computer,
              if (readOnly) strings.toolReadOnly,
              if (status != RuntimeDiscoveryStatus.ready) discoveryLabel(strings, status),
              ...usage,
            ]),
            peerId: computer == null ? peerId : null,
          ),
        );
    }
  }
  if (name == 'list_runtimes') {
    final partners = data['partners'] ?? const [];
    if (partners is! List) return null;
    for (final partner in partners) {
      if (partner is! _Json) return null;
      final title = _name(partner['name']);
      if (title == null) return null;
      rows.add(_ToolRow(title, strings.toolPartner));
    }
  }
  return (rows: rows, available: name == 'list_runtimes' ? ready : null);
}

class _ToolList extends StatelessWidget {
  const _ToolList(this.id, this.rows, this.timeline);

  final String id;
  final List<_ToolRow> rows;
  final Timeline timeline;
  static const _limit = 5;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final fold = 'tool-list:$id';
    final shown = _isOpen(context, fold) ? rows : rows.take(_limit);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (index, row) in shown.indexed) ...[
          if (index != 0) Divider(height: 1, thickness: 1, color: context.colors.borderSubtle),
          _row(context, row),
        ],
        if (rows.length > _limit)
          FoldButton(fold, open: strings.showLess, closed: strings.toolMore(rows.length - _limit)),
      ],
    );
  }

  Widget _row(BuildContext context, _ToolRow row) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    final (:title, :chat) = _chatOf(
      context,
      timeline,
      sessionId: row.sessionId,
      delegationId: row.delegationId,
      parentSessionId: row.parentSessionId,
    );
    final peer = row.peerId == null ? null : _name(RequestScope.of(context).nameOf(row.peerId!));
    final status = chat == null || row.note != null
        ? null
        : switch (chat.computer.activityOf(chat.session.id)?.status) {
            _ when chat.computer.waitingIn(chat.session.id) => 'waiting',
            ExecutionStatus.running => 'running',
            ExecutionStatus.completed => 'done',
            ExecutionStatus.failed => 'error',
            ExecutionStatus.cancelled => 'cancelled',
            null => null,
          };
    final label = row.title ?? title ?? (chat == null ? null : strings.untitledTask);
    final note = _join([peer, row.note, if (status != null) strings.chatLinkStatus(status)]);
    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: chat == null ? sizes.stepRow : 44),
      child: Row(
        spacing: 6,
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  if (label != null)
                    TextSpan(
                      text: label,
                      style: sizes.ui(chat == null ? colors.textPrimary : colors.link, weight: FontWeight.w600),
                    ),
                  if (note.isNotEmpty)
                    TextSpan(text: label == null ? note : '  $note', style: sizes.ui(colors.textBody)),
                ],
              ),
            ),
          ),
          if (chat != null) LineIcon(LineIcons.caretRight, size: 16, color: colors.textTertiary),
        ],
      ),
    );
    return chat == null
        ? content
        : InkWell(
            onTap: () => SessionPage.open(context, chat.computer, chat.session, title: label),
            child: content,
          );
  }
}
