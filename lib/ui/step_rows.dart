import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/conversation.dart';
import '../state/session_images.dart';
import '../state/shell.dart';
import '../state/timeline.dart';
import 'item_rows.dart';
import 'markdown.dart';
import 'request_rows.dart';
import 'session_picture.dart';
import 'theme.dart';
import 'timeline_view.dart';
import 'tokens.gen.dart';

/// 连续的思考和工具调用。多于一步时合成一行摘要，点开后逐条列出。
class StepsRow extends StatelessWidget {
  const StepsRow(this.id, this.steps, this.timeline, {super.key});

  final String id;
  final List<SessionItem> steps;
  final Timeline timeline;

  @override
  Widget build(BuildContext context) {
    if (steps.length == 1) return _Step(steps.single, timeline, standalone: true);
    final strings = Strings.of(context);
    final colors = context.colors;
    final current = steps.where(_isRunning).lastOrNull;
    final awaiting = current != null && timeline.awaiting(current);
    final failed = steps.where((step) => _statusOf(step) == ItemStatus.failed && !timeline.denied(step)).length;
    final failures = failed > 0 ? strings.stepsFailed(failed) : null;
    final foldId = 'steps:$id';
    final open = _isOpen(context, foldId);
    // 思考只在没有别的步骤时才有图标。
    final used = {...steps.map(_kindOf)}..remove(ToolKind.think);
    final kinds = used.isEmpty ? const [ToolKind.think] : used.take(3).toList();
    final style = context.sizes.meta(colors.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FoldRow(
          id: foldId,
          leading: SizedBox(
            width: 20 + 15.0 * (kinds.length - 1),
            height: 20,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final (index, kind) in kinds.indexed)
                  Positioned(
                    left: 15.0 * index,
                    child: ToolChip(kind, outlined: index > 0),
                  ),
              ],
            ),
          ),
          title: current == null
              ? Text(
                  [_summary(strings), ?failures].join(' · '),
                  // 失败数写在最后，多留一行免得被截掉。
                  maxLines: open ? null : (failures == null ? 1 : 2),
                  overflow: open ? null : TextOverflow.ellipsis,
                  style: style,
                )
              : Wrap(
                  spacing: 9,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          if (awaiting)
                            TextSpan(
                              text: '${strings.stepAwaiting} ',
                              style: TextStyle(color: colors.waiting),
                            )
                          else if (_tenonLabel(strings, current) == null)
                            TextSpan(text: '${strings.stepKind(_kindOf(current).value)} '),
                          TextSpan(text: stepDetail(strings, current)),
                        ],
                      ),
                      maxLines: _maxLines(awaiting),
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                    if (failures != null) Text(failures, style: style),
                  ],
                ),
          trailing: [
            if (current == null)
              ?_took(timeline.elapsedOf(steps))
            else if (!awaiting)
              _Running(current, timeline.sinceOf(steps)),
          ],
        ),
        if (open)
          for (final step in steps) _Step(step, timeline, rail: step != steps.last),
      ],
    );
  }

  String _summary(Strings strings) {
    // 改同一个文件几次只算一个文件，没有路径的各算一次。
    final counts = <ToolKind, Set<String>>{};
    // Tenon 自己的工具写出前两种，其余和别的工具一起计数。
    final named = <String, int>{};
    for (final step in steps.whereType<ToolItem>()) {
      final label = _tenonLabel(strings, step);
      if (label != null && (named.containsKey(label) || named.length < 2)) {
        named[label] = (named[label] ?? 0) + 1;
        continue;
      }
      final kind = switch (step.kind) {
        ToolKind.think || ToolKind.switchMode => ToolKind.other,
        final kind => kind,
      };
      final byFile = const {ToolKind.read, ToolKind.edit, ToolKind.delete, ToolKind.move}.contains(kind);
      final paths = byFile ? _pathsOf(step) : const <String>[];
      (counts[kind] ??= {}).addAll(paths.isEmpty ? [step.id] : paths);
    }
    if (counts.isEmpty && named.isEmpty) return strings.stepsThought;
    return [
      for (final MapEntry(:key, :value) in named.entries) value > 1 ? strings.stepTimes(key, value) : key,
      for (final MapEntry(:key, :value) in counts.entries) strings.stepCount(key.value, value.length),
    ].join(' · ');
  }
}

ToolKind _kindOf(SessionItem step) => step is ToolItem ? step.kind : ToolKind.think;

ItemStatus _statusOf(SessionItem step) => step is ToolItem ? step.status : (step as ReasoningItem).status;

/// 等用户批准时多留一行，看得到要批准的是什么。
int _maxLines(bool awaiting) => awaiting ? 2 : 1;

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

/// Claude 是 mcp__tenon__delegate，Pi 和 Grok 可能是 tenon__delegate，Codex 是 tenon / delegate。
final _tenonTool = RegExp(r'^(?:mcp__tenon__|tenon__|tenon / )([a-z_]+)$');

/// Tenon 自己的工具在界面上的说法，已经是完整的动作。同一个工具能做几件事时按 op 区分，其他工具返回 null。
String? _tenonLabel(Strings strings, SessionItem step) {
  if (step is! ToolItem) return null;
  final name = _tenonTool.firstMatch(step.title)?.group(1);
  if (name == null) return null;
  final byOp = switch (step.rawInput) {
    {'op': final String op} => strings.tenonTool('${name}__$op'),
    _ => '',
  };
  final label = byOp.isEmpty ? strings.tenonTool(name) : byOp;
  return label.isEmpty ? null : label;
}

/// 思考的第一行作标题，其余是正文。[repeats] 表示第一行本身就是正文的开头，不是单独的标题。
({String title, String body, bool repeats}) _thought(String text) {
  final all = text.trim();
  final first = firstLine(all);
  final title = md.Document(encodeHtml: false)
      .parseInline(first)
      .map((node) => node.textContent)
      .join()
      .replaceAll(RegExp(r'^[#*\s]+|\*\*|\*+$'), '');
  final rest = all.substring(first.length).trim();
  final heading = RegExp(r'^(?:#+\s.*|\*\*[^*]+\*\*)\s*$').hasMatch(first);
  // 一句话在标题里就能看全，更长的才留作正文。
  final repeats = !heading && (rest.isNotEmpty || title.length > 80);
  return (title: title, body: repeats ? all : rest, repeats: repeats);
}

/// 这一步的对象：命令、文件名、查询词、Tenon 工具的说法或标题。
String stepDetail(Strings strings, SessionItem step) {
  if (step is ReasoningItem) return _thought(step.text).title;
  if (_tenonLabel(strings, step) case final label?) return label;
  final ToolItem(:kind, :title, :command, :rawInput) = step as ToolItem;
  if (kind == ToolKind.execute) return commandTitle(unwrapShell(command ?? title));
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

/// 成功回执只写操作和 ID。保留这次实际提交的内容，不回查可能已再次修改的记忆。
({bool update, String id, String body, String? project})? _memory(SessionItem item) {
  if (item is! ToolItem ||
      item.status != ItemStatus.completed ||
      !const {'mcp__tenon__memory_item', 'tenon__memory_item', 'tenon / memory_item'}.contains(item.title)) {
    return null;
  }
  final input = item.rawInput;
  if (input case {'op': 'create' || 'update', 'id': final String id, 'content': final String body}
      when body.isNotEmpty) {
    final project = input['projectId'];
    return (update: input['op'] == 'update', id: id, body: body, project: project is String ? project : null);
  }
  return null;
}

class _Step extends StatelessWidget {
  const _Step(this.step, this.timeline, {this.rail = false, this.standalone = false});

  final SessionItem step;
  final Timeline timeline;

  /// 下面还有同一组的步骤，用竖线连到下一步。
  final bool rail;
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final step = this.step;
    final kind = _kindOf(step);
    final status = _statusOf(step);
    final denied = status == ItemStatus.failed && timeline.denied(step);
    final failed = status == ItemStatus.failed && !denied;
    final awaiting = _isRunning(step) && timeline.awaiting(step);
    final diffs = step is ToolItem ? step.content.whereType<DiffContent>().toList() : const <DiffContent>[];
    final memory = _memory(step);
    final sections = memory == null
        ? _sections(context, step)
        : <Widget>[
            Text([memory.id, ?memory.project].join(' · '), style: context.sizes.meta(colors.textTertiary)),
            SelectableText(memory.body, style: context.sizes.body(colors.textBody)),
          ];
    final open = _isOpen(context, step.id);
    // 展开后正文里就有全文时，标题不重复。不能展开的直接显示全文。
    final repeats = step is ToolItem ? step.command != null : _thought((step as ReasoningItem).text).repeats;
    final full = sections.isEmpty || (open && !repeats);
    final detail = memory == null
        ? stepDetail(strings, step)
        : (memory.update ? strings.memoryUpdate : strings.memoryCreate);
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FoldRow(
          id: sections.isEmpty ? null : step.id,
          compact: !standalone,
          leading: ToolChip(kind, failed: failed),
          title: standalone && step is ReasoningItem
              ? Text(
                  [strings.stepKind(kind.value), if (detail.isNotEmpty) detail].join(' · '),
                  maxLines: full ? null : 1,
                  overflow: full ? null : TextOverflow.ellipsis,
                  style: context.sizes.meta(colors.textSecondary),
                )
              : Text.rich(
                  TextSpan(
                    children: [
                      // 和命令接在一起写，换行后命令能用整行的宽度。
                      if (awaiting)
                        TextSpan(
                          text: '${strings.stepAwaiting} ',
                          style: context.sizes.meta(colors.waiting, weight: FontWeight.w600),
                        )
                      else if (memory == null && _tenonLabel(strings, step) == null)
                        TextSpan(
                          text: '${strings.stepKind(kind.value)} ',
                          style: context.sizes.meta(colors.textBody, weight: FontWeight.w600),
                        ),
                      TextSpan(
                        text: detail,
                        style: const {ToolKind.search, ToolKind.think, ToolKind.other}.contains(kind)
                            ? context.sizes.meta(colors.textSecondary)
                            : context.sizes.code(colors.textSecondary),
                      ),
                    ],
                  ),
                  maxLines: full ? null : _maxLines(awaiting),
                  overflow: full ? null : TextOverflow.ellipsis,
                ),
          trailing: [
            if (diffs.isNotEmpty) DiffCount(diffs),
            if (failed)
              DecoratedBox(
                decoration: BoxDecoration(color: colors.errorSurface, borderRadius: TenonRadius.full),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                  child: Text(strings.itemStatus(status.value), style: context.sizes.meta(colors.error)),
                ),
              )
            else if (denied || status == ItemStatus.cancelled)
              Text(
                denied ? strings.approvalDecision('deny') : strings.itemStatus(status.value),
                style: context.sizes.meta(colors.textTertiary),
              ),
            if (!_isRunning(step))
              ?_took(timeline.elapsedOf([step]))
            else if (!awaiting)
              _Running(step, timeline.sinceOf([step])),
          ],
        ),
        if (sections.isNotEmpty && open)
          Padding(
            padding: const EdgeInsets.only(left: 29, bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: sections),
          ),
      ],
    );
    if (!rail) return column;
    return CustomPaint(painter: _Rail(colors.borderSubtle, context.sizes.stepRow), child: column);
  }

  static List<Widget> _sections(BuildContext context, SessionItem step) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final note = context.sizes.meta(colors.textTertiary);
    if (step is ReasoningItem) {
      final body = _thought(step.text).body;
      return [if (body.isNotEmpty) MarkdownText(body, small: true)];
    }
    final ToolItem(:kind, :command, :cwd, :output, :exitCode, :content, :locations, :rawInput) = step as ToolItem;
    final RequestScope(conversation: Conversation(:ordinary), :directory) = RequestScope.of(context);
    String preview(String text) {
      if (step.outputTruncated != true || text.runes.length != 1024) return text;
      return '${String.fromCharCodes(text.runes.take(512))}\n…\n${String.fromCharCodes(text.runes.skip(512))}';
    }

    final hasDiff = content.any((item) => item is DiffContent);
    final images = step.status == ItemStatus.completed && RequestScope.of(context).conversation.images.supported;
    final embedded = content.whereType<RefContent>().any((item) => item.uri.startsWith('tenon-image:'));
    final path = locations.singleOrNull?.path;
    final outputs = [
      if ((ordinary || const {ToolKind.search, ToolKind.fetch, ToolKind.other}.contains(kind)) && rawInput != null)
        const JsonEncoder.withIndent('  ').convert(rawInput),
      if (output != null && output.isNotEmpty) preview(output),
      for (final item in content)
        if (item case MarkdownContent(:final text)) preview(text),
    ];
    return [
      if (images &&
          kind == ToolKind.read &&
          !embedded &&
          path != null &&
          (step.title == 'image_view' || imagePath.hasMatch(path)))
        SessionPicture(name: path.split('/').last, itemId: step.id),
      if (!hasDiff)
        for (final ToolLocation(:path, :line) in locations) Text(line == null ? path : '$path:$line', style: note),
      if (command != null || outputs.isNotEmpty)
        _Block(step.id, command: command == null ? null : unwrapShell(command), outputs: outputs),
      if (step.outputTruncated == true) Text(strings.relayClipped, style: note),
      if (cwd != null && directory != null && cwd != directory) Text(strings.approvalCwd(cwd), style: note),
      if (exitCode != null && exitCode != 0) Text(strings.exitCode(exitCode), style: note),
      for (final (index, item) in content.indexed)
        if (item is DiffContent)
          // 只改了一个文件时，增减行数已经写在上面。
          DiffView(item, count: content.length > 1)
        else if (item case RefContent(:final title, :final uri))
          if (!uri.startsWith('tenon-image:'))
            Text('$title\n$uri', style: note)
          else if (images)
            SessionPicture(name: title, itemId: step.id, contentIndex: index)
          else
            Text(title, style: note),
    ];
  }
}

/// 命令和输出合在一块，中间用细线隔开，右上角一起复制。
class _Block extends StatelessWidget {
  const _Block(this.id, {required this.command, required this.outputs});

  /// 命令多于这么多行时先收起。
  static const _lines = 4;

  /// 只显示输出末尾这么多字符，复制时不截。
  static const _limit = 10000;

  final String id;
  final String? command;
  final List<String> outputs;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final command = this.command;
    final lines = '\n'.allMatches(command ?? '').length + 1;
    final foldId = 'command:$id';
    final folded = lines > _lines;

    /// 第一段右边给复制按钮留位置。
    Widget text(String text, {bool first = false, bool output = true}) => ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 260),
      child: SingleChildScrollView(
        // 输出停在末尾。
        reverse: output,
        primary: false,
        padding: EdgeInsets.fromLTRB(12, 8, first ? 44 : 12, 8),
        child: SizedBox(
          width: double.infinity,
          child: Text(text, style: context.sizes.code(output ? colors.textPrimary : colors.textSecondary)),
        ),
      ),
    );
    final parts = [
      if (command != null)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (folded)
              Padding(
                padding: const EdgeInsets.only(left: 12, right: 44),
                child: FoldRow(
                  id: foldId,
                  title: Text(strings.fullCommand(lines), style: context.sizes.meta(colors.textTertiary)),
                ),
              ),
            if (!folded || _isOpen(context, foldId)) text(command, first: !folded, output: false),
          ],
        ),
      for (final (index, output) in outputs.indexed)
        text(tail(output, _limit).trimRight(), first: command == null && index == 0),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Material(
          color: colors.field,
          borderRadius: TenonRadius.md,
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 只有一行时也放得下复制按钮。
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Align(alignment: Alignment.centerLeft, heightFactor: 1, child: parts.first),
                  ),
                  for (final part in parts.skip(1)) ...[
                    Divider(height: 1, thickness: 1, color: colors.borderSubtle),
                    part,
                  ],
                ],
              ),
              Positioned(
                top: 0,
                right: 0,
                width: 44,
                height: 44,
                child: IconButton(
                  tooltip: MaterialLocalizations.of(context).copyButtonLabel,
                  icon: Icon(PhosphorIcons.copy, size: 16, color: colors.textTertiary),
                  onPressed: () => copyText(context, [?command, ...outputs].join('\n\n')),
                ),
              ),
            ],
          ),
        ),
        if (outputs.any((output) => output.length > _limit))
          Text(strings.outputTruncated, style: context.sizes.meta(colors.textTertiary)),
      ],
    );
  }
}

/// 没结束的一步：正在执行并计时，或者只知道上次同步时还没结束。
class _Running extends StatelessWidget {
  const _Running(this.step, this.since);

  final SessionItem step;

  /// 从什么时候开始计时，合并的几步从整段算起。
  final int? since;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    if (!RequestScope.of(context).live) {
      return Icon(PhosphorIcons.cloudSlash, size: 14, color: colors.textTertiary, semanticLabel: strings.workingStale);
    }
    if (_statusOf(step) == ItemStatus.pending) {
      return Text(strings.itemStatus('pending'), style: context.sizes.meta(colors.textTertiary));
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        if (since case final since?)
          Flexible(
            child: StreamBuilder(
              stream: Stream<void>.periodic(const Duration(seconds: 1)),
              builder: (_, _) => _took(DateTime.now().millisecondsSinceEpoch - since) ?? const SizedBox(),
            ),
          ),
        const Spinner(),
      ],
    );
  }
}

/// 用了多久，不知道或不到一秒的不写。
Widget? _took(int? milliseconds) => milliseconds == null || milliseconds < 1000 ? null : _Elapsed(milliseconds);

class _Elapsed extends StatelessWidget {
  const _Elapsed(this.milliseconds);

  final int milliseconds;

  @override
  Widget build(BuildContext context) {
    final time = Duration(milliseconds: milliseconds);
    final text = time.inMinutes < 1
        ? '${time.inSeconds}s'
        : time.inHours < 1
        ? '${time.inMinutes}m ${time.inSeconds % 60}s'
        : '${time.inHours}h ${time.inMinutes % 60}m';
    return Text(text, style: context.sizes.meta(context.colors.textTertiary));
  }
}

/// 从这一步的图标连到下一步的竖线。
class _Rail extends CustomPainter {
  const _Rail(this.color, this.height);

  final Color color;
  final double height;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawLine(
    Offset(10, height / 2 + 10),
    Offset(10, size.height + height / 2 - 10),
    Paint()
      ..color = color
      ..strokeWidth = 1.5,
  );

  @override
  bool shouldRepaint(_Rail old) => old.color != color || old.height != height;
}

/// 工具的圆形图标，彩色或灰色由外观设置决定。[outlined] 时描一圈卡片的底色，叠在前一个上面。
class ToolChip extends StatelessWidget {
  const ToolChip(this.kind, {super.key, this.failed = false, this.outlined = false});

  final ToolKind kind;
  final bool failed;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (kind) {
      ToolKind.read => (PhosphorIcons.fileTextFill, ToolTokens.read),
      ToolKind.edit => (PhosphorIcons.pencilSimpleFill, ToolTokens.edit),
      ToolKind.delete => (PhosphorIcons.trashFill, ToolTokens.edit),
      ToolKind.move => (PhosphorIcons.fileArrowUpFill, ToolTokens.edit),
      ToolKind.search => (PhosphorIcons.magnifyingGlassFill, ToolTokens.search),
      ToolKind.fetch => (PhosphorIcons.globeFill, ToolTokens.search),
      ToolKind.execute => (PhosphorIcons.terminalWindowFill, ToolTokens.exec),
      ToolKind.think => (PhosphorIcons.brainFill, ToolTokens.think),
      ToolKind.switchMode => (PhosphorIcons.swapFill, ToolTokens.think),
      ToolKind.other => (PhosphorIcons.wrenchFill, ToolTokens.think),
    };
    final colors = context.colors;
    final gray = colors.grayTools && !failed;
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: failed
            ? ToolTokens.fail
            : gray
            ? colors.field
            : color,
        border: outlined
            ? Border.all(color: colors.raised, width: 1.5, strokeAlign: BorderSide.strokeAlignOutside)
            : null,
      ),
      child: Icon(icon, size: 12, color: gray ? colors.textSecondary : Colors.white),
    );
  }
}

bool _isOpen(BuildContext context, String id) => context.findAncestorStateOfType<TimelineViewState>()!.isOpen(id);

/// 点一下展开或收起的一行，箭头跟在文字后面。[id] 为 null 时不能展开，没有箭头。
class FoldRow extends StatelessWidget {
  const FoldRow({
    super.key,
    required this.id,
    this.leading,
    required this.title,
    this.trailing = const [],
    this.compact = false,
  });

  final String? id;
  final Widget? leading;
  final Widget title;

  /// 靠右的用时和状态，最多占一半宽，放不下时换行。
  final List<Widget> trailing;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final id = this.id;
    final open = id != null && _isOpen(context, id);
    return Semantics(
      expanded: id == null ? null : open,
      child: InkWell(
        borderRadius: TenonRadius.md,
        onTap: id == null ? null : () => context.findAncestorStateOfType<TimelineViewState>()!.toggle(context, id),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? context.sizes.stepRow : 44),
          child: LayoutBuilder(
            builder: (context, bounds) => Row(
              spacing: 9,
              children: [
                ?leading,
                Expanded(
                  child: Row(
                    spacing: 6,
                    children: [
                      Flexible(child: title),
                      if (id != null)
                        Icon(
                          open ? PhosphorIcons.caretDown : PhosphorIcons.caretRight,
                          size: 14,
                          color: context.colors.textTertiary,
                        ),
                    ],
                  ),
                ),
                if (trailing.isNotEmpty)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: bounds.maxWidth / 2),
                    child: Wrap(
                      spacing: 8,
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: trailing,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 要批准的原文，全部展开。
class CodeBox extends StatelessWidget {
  const CodeBox(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: colors.code, borderRadius: TenonRadius.md),
      child: Text(text, style: context.sizes.code(colors.textPrimary)),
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
        style: context.sizes.code(colors.textTertiary),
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
  const DiffView(this.diff, {super.key, this.full = false, this.count = true});

  static const _limit = 200;

  final DiffContent diff;
  final bool full;

  /// 写不写增减行数。
  final bool count;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final all = diffLines(diff);
    final lines = full ? all : all.take(_limit).toList();
    final note = context.sizes.meta(colors.textTertiary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(child: Text(diff.path, style: note)),
            if (full && diff.oldText == '') Text(strings.newFile, style: note),
            if (count) DiffCount([diff]),
          ],
        ),
        if (lines.isNotEmpty) _DiffLines(lines),
        if (diff.truncated || lines.length < all.length) Text(strings.diffTruncated, style: note),
      ],
    );
  }
}

/// 每行带行号，新增和删除的整行铺底色。
class _DiffLines extends StatelessWidget {
  const _DiffLines(this.lines);

  final List<DiffLine> lines;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = context.sizes.code(colors.textPrimary);
    final digits = lines.map((line) => '${line.number ?? ''}'.length).reduce(max);
    return LayoutBuilder(
      builder: (context, constraints) => Container(
        width: double.infinity,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: colors.code, borderRadius: TenonRadius.md),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: CustomPaint(
              painter: _Stripes([
                for (final line in lines)
                  switch (line.mark) {
                    '+' => colors.successSurface,
                    '-' => colors.errorSurface,
                    _ => null,
                  },
              ], height: MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: _Stripes.top),
                child: Text.rich(
                  TextSpan(
                    style: style,
                    children: [
                      for (final (index, (:mark, :text, :number)) in lines.indexed) ...[
                        TextSpan(
                          text:
                              '${index > 0 ? '\n' : ''}${'${number ?? ''}'.padLeft(digits)} ${mark == '@' ? '' : '$mark '}',
                          style: TextStyle(color: colors.textSecondary),
                        ),
                        TextSpan(
                          text: text,
                          style: mark == '@' ? TextStyle(color: colors.textTertiary) : null,
                        ),
                      ],
                    ],
                  ),
                  // 每行一样高，和底色对得上。
                  strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Stripes extends CustomPainter {
  const _Stripes(this.stripes, {required this.height});

  static const top = 8.0;

  final List<Color?> stripes;
  final double height;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (index, color) in stripes.indexed) {
      if (color == null) continue;
      canvas.drawRect(Rect.fromLTWH(0, top + index * height, size.width, height), Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_Stripes old) => !listEquals(old.stripes, stripes) || old.height != height;
}
