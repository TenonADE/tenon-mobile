import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import 'item_rows.dart';
import 'step_rows.dart';
import 'theme.dart';

/// 审批：等待时显示要确认的内容，处理后收成一行。
class ApprovalCard extends StatelessWidget {
  const ApprovalCard(this.item, {super.key, required this.tool});

  final ApprovalItem item;

  /// 要确认的那次工具调用。
  final SessionItem? tool;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final ApprovalItem(:status, :prompt, :decision, :decidedBy, :diffs, :mcpServerName) = item;
    final tool = this.tool;
    if (status != RequestStatus.pending) {
      final allowed = decision != null && decision != ApprovalDecision.deny && decision != ApprovalDecision.cancel;
      return InfoLine(
        allowed ? Icons.check : Icons.close,
        [
          decision == null ? strings.requestExpired : strings.approvalDecision(decision.value),
          if (decidedBy == ApprovalItemDecidedBy.unattended) strings.approvedUnattended,
          if (decidedBy == ApprovalItemDecidedBy.agent) strings.approvedByAgent,
          tool is ToolItem ? stepDetail(tool) : prompt,
        ].join(' · '),
      );
    }
    return _PendingCard(
      title: strings.needsApproval,
      server: mcpServerName,
      prompt: prompt,
      children: [
        if (tool is ToolItem && tool.command != null) CodeBox(tool.command!),
        for (final diff in diffs ?? const <DiffContent>[]) DiffView(diff),
      ],
    );
  }
}

/// 提问：等待时显示问题和选项，处理后显示问题和回答。
class QuestionCard extends StatelessWidget {
  const QuestionCard(this.item, {super.key});

  final QuestionItem item;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final QuestionItem(:status, :prompt, :options, :elicitation) = item;
    final text = TextStyle(fontSize: 13.5, height: 1.4, color: colors.textPrimary);
    final note = TextStyle(fontSize: 12, height: 1.4, color: colors.textSecondary);
    if (status != RequestStatus.pending) {
      return InfoLine(
        status == RequestStatus.answered ? Icons.check : Icons.close,
        '${status == RequestStatus.answered ? strings.questionAnswered : strings.requestExpired} · $prompt',
        detail: _answer(strings),
      );
    }
    return _PendingCard(
      title: strings.needsAnswer,
      server: switch (elicitation) {
        McpForm(:final serverName) || McpUrl(:final serverName) => serverName,
        null => null,
      },
      prompt: prompt,
      children: [
        if (elicitation case McpUrl(:final url)) Text(url, style: note),
        if (elicitation case McpForm(:final fields))
          for (final field in fields.values) Text('· ${field.label}', style: text)
        else
          for (final QuestionOption(:label, :description) in options)
            Text.rich(
              TextSpan(
                text: '· $label',
                style: text,
                children: [if (description != null) TextSpan(text: '\n$description', style: note)],
              ),
            ),
      ],
    );
  }

  String? _answer(Strings strings) {
    final answer = item.answer;
    if (item.secret) return strings.questionSecret;
    if (answer == null) return null;
    final fields = switch (item.elicitation) {
      McpForm(:final fields) => fields,
      _ => const <String, McpFormField>{},
    };
    String label(List<QuestionOption>? options, Object? id) =>
        options?.where((option) => option.id == id).firstOrNull?.label ?? '$id';
    return [
      for (final id in answer.selected) label(item.options, id),
      if (answer.text.isNotEmpty) answer.text,
      for (final MapEntry(:key, :value) in (answer.mcpContent ?? const <String, Object?>{}).entries)
        '${fields[key]?.label ?? key}: ${[
          for (final id in value is List<Object?> ? value : [value]) label(fields[key]?.options, id),
        ].join(', ')}',
    ].join('\n');
  }
}

class _PendingCard extends StatelessWidget {
  const _PendingCard({required this.title, required this.server, required this.prompt, required this.children});

  final String title;

  /// 发起请求的 MCP 服务。
  final String? server;
  final String prompt;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: colors.waitingSurface, borderRadius: TenonRadius.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            title,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: colors.waiting),
          ),
          Text(
            prompt,
            style: TextStyle(fontSize: 14.5, height: 1.4, fontWeight: FontWeight.w500, color: colors.textPrimary),
          ),
          if (server case final server?)
            Text(strings.mcpServer(server), style: TextStyle(fontSize: 12, color: colors.textSecondary)),
          ...children,
          Text(strings.handleOnComputer, style: TextStyle(fontSize: 12.5, color: colors.textSecondary)),
        ],
      ),
    );
  }
}
