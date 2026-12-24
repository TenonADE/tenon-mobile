import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/timeline.dart';
import 'item_rows.dart';
import 'markdown.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// 连续的思考和工具调用。多于一步时合成一行摘要，点开后逐条列出。
class StepsRow extends StatelessWidget {
  const StepsRow(this.id, this.steps, this.timeline, {super.key});

  final String id;
  final List<SessionItem> steps;
  final Timeline timeline;

  @override
  Widget build(BuildContext context) {
    if (steps.length == 1) return _step(steps.single);
    final strings = Strings.of(context);
    final colors = context.colors;
    final current = steps.where(_isRunning).lastOrNull;
    final failed = steps.where((step) => _statusOf(step) == ItemStatus.failed && !timeline.denied(step)).length;
    final foldId = 'steps:$id';
    // 运行中显示的是当前一步，全文在下面那一步里。
    final full = current == null && _isOpen(context, foldId);
    return _Fold(
      id: foldId,
      header: [
        if (current != null) const Spinner() else Icon(Icons.layers_outlined, size: 15, color: colors.textTertiary),
        Expanded(
          child: Text(
            current == null ? _summary(strings) : '${strings.stepKind(_kindOf(current).value)} ${stepDetail(current)}',
            maxLines: full ? null : 1,
            overflow: full ? null : TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: colors.textPrimary),
          ),
        ),
        if (failed > 0) Text(strings.stepsFailed(failed), style: TextStyle(fontSize: 11.5, color: colors.error)),
      ],
      body: () => Padding(
        padding: const EdgeInsets.all(8),
        child: Column(spacing: 6, children: [for (final step in steps) _step(step)]),
      ),
    );
  }

  _Step _step(SessionItem step) => _Step(step, denied: _statusOf(step) == ItemStatus.failed && timeline.denied(step));

  String _summary(Strings strings) {
    // 改同一个文件几次只算一个文件，没有路径的各算一次。
    final counts = <ToolKind, Set<String>>{};
    for (final step in steps.whereType<ToolItem>()) {
      final kind = switch (step.kind) {
        ToolKind.think || ToolKind.switchMode => ToolKind.other,
        final kind => kind,
      };
      final byFile = const {ToolKind.read, ToolKind.edit, ToolKind.delete, ToolKind.move}.contains(kind);
      final paths = byFile ? _pathsOf(step) : const <String>[];
      (counts[kind] ??= {}).addAll(paths.isEmpty ? [step.id] : paths);
    }
    if (counts.isEmpty) return strings.stepsThought;
    return [for (final MapEntry(:key, :value) in counts.entries) strings.stepCount(key.value, value.length)]
        .join(' · ');
  }
}

ToolKind _kindOf(SessionItem step) => step is ToolItem ? step.kind : ToolKind.think;

ItemStatus _statusOf(SessionItem step) => step is ToolItem ? step.status : (step as ReasoningItem).status;

bool _isRunning(SessionItem step) => const {ItemStatus.pending, ItemStatus.running}.contains(_statusOf(step));

List<String> _pathsOf(ToolItem tool) {
  final diffs = tool.content.whereType<DiffContent>();
  return {
    if (diffs.isNotEmpty)
      for (final diff in diffs) diff.path
    else
      for (final location in tool.locations) location.path,
  }.toList();
}

/// 这一步的对象：命令、文件名、查询词或标题。
String stepDetail(SessionItem step) {
  if (step is ReasoningItem) return firstLine(step.text).replaceAll(RegExp(r'^[#*\s]+|\*+$'), '');
  final ToolItem(:kind, :title, :command, :rawInput) = step as ToolItem;
  if (kind == ToolKind.execute) return firstLine(command ?? title);
  if (kind == ToolKind.search || kind == ToolKind.fetch) {
    // 标题常常只有工具名，输入里有查询词或网址时用它。
    if (rawInput case {'pattern': final String text} || {'query': final String text} || {'url': final String text}) {
      return text;
    }
    return title;
  }
  final files = [for (final path in _pathsOf(step)) path.split('/').last];
  return files.isEmpty ? title : files.join(', ');
}

class _Step extends StatelessWidget {
  const _Step(this.step, {required this.denied});

  final SessionItem step;
  final bool denied;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final step = this.step;
    final kind = _kindOf(step);
    final status = _statusOf(step);
    final failed = status == ItemStatus.failed && !denied;
    final diffs = step is ToolItem ? step.content.whereType<DiffContent>().toList() : const <DiffContent>[];
    final sections = _sections(strings, colors, step);
    // 命令和思考展开后正文里就有全文，标题不重复。不能展开的直接显示全文。
    final full = sections.isEmpty || (step is ToolItem && step.command == null && _isOpen(context, step.id));
    return _Fold(
      id: step.id,
      header: [
        if (status == ItemStatus.running)
          const Spinner()
        else
          Icon(_icons[kind], size: 15, color: failed ? colors.error : colors.textTertiary),
        Text(
          strings.stepKind(kind.value),
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: colors.textPrimary),
        ),
        Expanded(
          child: Text(
            stepDetail(step),
            maxLines: full ? null : 1,
            overflow: full ? null : TextOverflow.ellipsis,
            style: kind == ToolKind.execute
                ? monospace.copyWith(fontSize: 12, color: colors.textSecondary)
                : TextStyle(fontSize: 13, color: colors.textSecondary),
          ),
        ),
        if (diffs.isNotEmpty) DiffCount(diffs),
        if (status == ItemStatus.failed || status == ItemStatus.cancelled || status == ItemStatus.pending)
          Text(
            denied ? strings.approvalDecision('deny') : strings.itemStatus(status.value),
            style: TextStyle(fontSize: 11.5, color: failed ? colors.error : colors.textTertiary),
          ),
      ],
      body: sections.isEmpty
          ? null
          : () => Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: sections),
            ),
    );
  }

  static List<Widget> _sections(Strings strings, TenonColors colors, SessionItem step) {
    final note = TextStyle(fontSize: 12, height: 1.4, color: colors.textTertiary);
    if (step is ReasoningItem) {
      return [if (step.text.isNotEmpty) MarkdownText(step.text, size: 13, color: colors.textSecondary)];
    }
    final ToolItem(:kind, :command, :output, :exitCode, :content, :locations, :rawInput) = step as ToolItem;
    final hasDiff = content.any((item) => item is DiffContent);
    return [
      if (command != null) CodeBox(command),
      if (!hasDiff)
        for (final ToolLocation(:path, :line) in locations) Text(line == null ? path : '$path:$line', style: note),
      if (const {ToolKind.search, ToolKind.fetch, ToolKind.other}.contains(kind) && rawInput != null)
        CodeBox(const JsonEncoder.withIndent('  ').convert(rawInput)),
      if (output != null && output.isNotEmpty) CodeBox(output),
      if (exitCode != null && exitCode != 0) Text(strings.exitCode(exitCode), style: note),
      for (final item in content)
        switch (item) {
          MarkdownContent(:final text) => CodeBox(text),
          DiffContent() => DiffView(item),
          RefContent(:final title, :final uri) => Text('$title\n$uri', style: note),
        },
    ];
  }

  static const _icons = {
    ToolKind.read: Icons.description_outlined,
    ToolKind.edit: Icons.edit_outlined,
    ToolKind.delete: Icons.delete_outline,
    ToolKind.move: Icons.drive_file_move_outline,
    ToolKind.search: Icons.search,
    ToolKind.execute: Icons.terminal,
    ToolKind.think: Icons.psychology_outlined,
    ToolKind.fetch: Icons.public,
    ToolKind.switchMode: Icons.swap_horiz,
    ToolKind.other: Icons.build_outlined,
  };
}

bool _isOpen(BuildContext context, String id) => context.findAncestorStateOfType<TimelineViewState>()!.isOpen(id);

/// 点一下展开的一块。[body] 为 null 时不能展开。
class _Fold extends StatelessWidget {
  const _Fold({required this.id, required this.header, required this.body});

  final String id;
  final List<Widget> header;
  final Widget Function()? body;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final open = body != null && _isOpen(context, id);
    return Material(
      color: colors.sunken,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: TenonRadius.xl,
        side: BorderSide(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: body == null ? null : open,
            child: InkWell(
              onTap: body == null
                  ? null
                  : () => context.findAncestorStateOfType<TimelineViewState>()!.toggle(context, id),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    spacing: 8,
                    children: [
                      ...header,
                      if (body != null)
                        Icon(open ? Icons.expand_less : Icons.expand_more, size: 16, color: colors.textTertiary),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (open) ...[Divider(height: 1, thickness: 1, color: colors.borderSubtle), body!()],
        ],
      ),
    );
  }
}

/// 命令、输出等原文。太高时在内部滚动，停在末尾。[full] 时全部展开。
class CodeBox extends StatelessWidget {
  const CodeBox(this.text, {super.key, this.full = false});

  static const _limit = 10000;

  final String text;
  final bool full;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Container(
          width: double.infinity,
          constraints: full ? null : const BoxConstraints(maxHeight: 260),
          decoration: BoxDecoration(color: colors.app, borderRadius: TenonRadius.md),
          child: SingleChildScrollView(
            reverse: true,
            primary: false,
            padding: const EdgeInsets.all(8),
            child: SizedBox(
              width: double.infinity,
              child: Text(
                full ? text : tail(text, _limit).trimRight(),
                style: monospace.copyWith(fontSize: 12, height: 1.5, color: colors.textPrimary),
              ),
            ),
          ),
        ),
        if (!full && text.length > _limit)
          Text(Strings.of(context).outputTruncated, style: TextStyle(fontSize: 11.5, color: colors.textTertiary)),
      ],
    );
  }
}

class DiffCount extends StatelessWidget {
  const DiffCount(this.diffs, {super.key});

  final List<DiffContent> diffs;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    int sum(int Function(DiffContent) count) => diffs.fold(0, (total, diff) => total + count(diff));
    return Text.rich(
      TextSpan(
        style: const TextStyle(fontSize: 11.5),
        children: [
          TextSpan(
            text: '+${sum((diff) => diff.additions)} ',
            style: TextStyle(color: colors.success),
          ),
          TextSpan(
            text: '−${sum((diff) => diff.deletions)}',
            style: TextStyle(color: colors.error),
          ),
        ],
      ),
    );
  }
}

/// 一个文件的改动。[full] 用于审批，显示收到的全部行，并标出新文件。
class DiffView extends StatelessWidget {
  const DiffView(this.diff, {super.key, this.full = false});

  static const _limit = 200;

  final DiffContent diff;
  final bool full;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final all = diffLines(diff);
    final lines = full ? all : all.take(_limit).toList();
    final note = TextStyle(fontSize: 12, height: 1.4, color: colors.textTertiary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(child: Text(diff.path, style: note)),
            if (full && diff.oldText == '') Text(strings.newFile, style: note),
            DiffCount([diff]),
          ],
        ),
        if (lines.isNotEmpty)
          Container(
            width: double.infinity,
            decoration: BoxDecoration(color: colors.app, borderRadius: TenonRadius.md),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(8),
              child: Text.rich(
                TextSpan(
                  style: monospace.copyWith(fontSize: 12, height: 1.5),
                  children: [
                    for (final (index, (:mark, :text)) in lines.indexed)
                      TextSpan(
                        text: '${index > 0 ? '\n' : ''}${mark == '@' ? '' : '$mark '}$text',
                        style: TextStyle(
                          color: switch (mark) {
                            '+' => colors.success,
                            '-' => colors.error,
                            _ => colors.textTertiary,
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        if (diff.truncated || lines.length < all.length) Text(strings.diffTruncated, style: note),
      ],
    );
  }
}
