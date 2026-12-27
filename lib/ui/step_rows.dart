import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/session_images.dart';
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
    final foldId = 'steps:$id';
    final open = _isOpen(context, foldId);
    final extra = max(0, steps.length - 3);
    final kinds = steps.skip(extra).map(_kindOf).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          id: foldId,
          children: [
            Icon(open ? PhosphorIcons.caretDown : PhosphorIcons.caretRight, size: 14, color: colors.textTertiary),
            Expanded(
              // 窄屏或大字时让失败数和计时换行，右侧图标不挤出卡片。
              child: Wrap(
                spacing: 9,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text.rich(
                    TextSpan(
                      children: current == null
                          ? [TextSpan(text: _summary(strings))]
                          : [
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
                    maxLines: open && current == null ? null : _maxLines(awaiting),
                    overflow: open && current == null ? null : TextOverflow.ellipsis,
                    style: context.sizes.meta(colors.textSecondary),
                  ),
                  if (failed > 0) Text(strings.stepsFailed(failed), style: context.sizes.meta(colors.error)),
                  if (current != null && !awaiting) _Running(current, timeline),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                SizedBox(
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
                if (extra > 0)
                  DecoratedBox(
                    decoration: BoxDecoration(color: colors.field, borderRadius: TenonRadius.full),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text('+$extra', style: context.sizes.meta(colors.textSecondary)),
                    ),
                  ),
              ],
            ),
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

/// 这一步的对象：命令、文件名、查询词、Tenon 工具的说法或标题。
String stepDetail(Strings strings, SessionItem step) {
  if (step is ReasoningItem) return firstLine(step.text).replaceAll(RegExp(r'^[#*\s]+|\*+$'), '');
  if (_tenonLabel(strings, step) case final label?) return label;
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
    // 命令和思考展开后正文里就有全文，标题不重复。不能展开的直接显示全文。
    final full = sections.isEmpty || (step is ToolItem && step.command == null && _isOpen(context, step.id));
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          id: sections.isEmpty ? null : step.id,
          compact: !standalone,
          children: [
            if (!standalone)
              ToolChip(kind, failed: failed)
            else if (sections.isNotEmpty)
              Icon(
                _isOpen(context, step.id) ? PhosphorIcons.caretDown : PhosphorIcons.caretRight,
                size: 14,
                color: colors.textTertiary,
              ),
            if (!awaiting && memory == null && _tenonLabel(strings, step) == null)
              Text(strings.stepKind(kind.value), style: context.sizes.meta(colors.textBody, weight: FontWeight.w600)),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    // 和命令接在一起写，换行后命令能用整行的宽度。
                    if (awaiting)
                      TextSpan(
                        text: '${strings.stepAwaiting} ',
                        style: context.sizes.meta(colors.waiting, weight: FontWeight.w600),
                      ),
                    TextSpan(
                      text: memory == null
                          ? stepDetail(strings, step)
                          : (memory.update ? strings.memoryUpdate : strings.memoryCreate),
                      style: const {ToolKind.search, ToolKind.think, ToolKind.other}.contains(kind)
                          ? context.sizes.meta(colors.textSecondary)
                          : context.sizes.code(colors.textSecondary),
                    ),
                  ],
                ),
                maxLines: full ? null : _maxLines(awaiting),
                overflow: full ? null : TextOverflow.ellipsis,
              ),
            ),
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
            if (_isRunning(step) && !awaiting)
              _Running(step, timeline)
            else if ((timeline.startOf(step), step.endedAt) case (final start?, final end?) when end - start >= 1000)
              _Elapsed(end - start),
            if (standalone) ToolChip(kind, failed: failed),
          ],
        ),
        if (sections.isNotEmpty && _isOpen(context, step.id))
          Padding(
            padding: EdgeInsets.only(left: standalone ? 23 : 29, bottom: 8),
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
      return [if (step.text.isNotEmpty) MarkdownText(step.text, small: true)];
    }
    final ToolItem(:kind, :command, :output, :exitCode, :content, :locations, :rawInput) = step as ToolItem;
    final ordinary = RequestScope.of(context).conversation.ordinary;
    String preview(String text) {
      if (step.outputTruncated != true || text.runes.length != 1024) return text;
      return '${String.fromCharCodes(text.runes.take(512))}\n…\n${String.fromCharCodes(text.runes.skip(512))}';
    }

    final hasDiff = content.any((item) => item is DiffContent);
    final images = step.status == ItemStatus.completed && RequestScope.of(context).conversation.images.supported;
    final embedded = content.whereType<RefContent>().any((item) => item.uri.startsWith('tenon-image:'));
    final path = locations.singleOrNull?.path;
    return [
      if (images &&
          kind == ToolKind.read &&
          !embedded &&
          path != null &&
          (step.title == 'image_view' || imagePath.hasMatch(path)))
        SessionPicture(name: path.split('/').last, itemId: step.id),
      if (command != null) CodeBox(command),
      if (!hasDiff)
        for (final ToolLocation(:path, :line) in locations) Text(line == null ? path : '$path:$line', style: note),
      if ((ordinary || const {ToolKind.search, ToolKind.fetch, ToolKind.other}.contains(kind)) && rawInput != null)
        CodeBox(const JsonEncoder.withIndent('  ').convert(rawInput)),
      if (step.outputTruncated == true) Text(strings.relayClipped, style: note),
      if (output != null && output.isNotEmpty) CodeBox(preview(output)),
      if (exitCode != null && exitCode != 0) Text(strings.exitCode(exitCode), style: note),
      for (final (index, item) in content.indexed)
        switch (item) {
          MarkdownContent(:final text) => CodeBox(preview(text)),
          // 只改了一个文件时，增减行数已经写在上面。
          DiffContent() => DiffView(item, count: content.length > 1),
          RefContent(:final title, :final uri) when uri.startsWith('tenon-image:') =>
            images ? SessionPicture(name: title, itemId: step.id, contentIndex: index) : Text(title, style: note),
          RefContent(:final title, :final uri) => Text('$title\n$uri', style: note),
        },
    ];
  }
}

/// 没结束的一步：正在执行并计时，或者只知道上次同步时还没结束。
class _Running extends StatelessWidget {
  const _Running(this.step, this.timeline);

  final SessionItem step;
  final Timeline timeline;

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
        if (timeline.startOf(step) case final start?)
          StreamBuilder(
            stream: Stream<void>.periodic(const Duration(seconds: 1)),
            builder: (_, _) => _Elapsed(DateTime.now().millisecondsSinceEpoch - start),
          ),
        const Spinner(),
      ],
    );
  }
}

/// 用了多久，不到一秒的不写。
class _Elapsed extends StatelessWidget {
  const _Elapsed(this.milliseconds);

  final int milliseconds;

  @override
  Widget build(BuildContext context) {
    if (milliseconds < 1000) return const SizedBox();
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

/// 工具的彩色圆形图标。[outlined] 时描一圈卡片的底色，叠在前一个上面。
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
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: failed ? ToolTokens.fail : color,
        border: outlined
            ? Border.all(color: context.colors.raised, width: 1.5, strokeAlign: BorderSide.strokeAlignOutside)
            : null,
      ),
      child: Icon(icon, size: 12, color: Colors.white),
    );
  }
}

bool _isOpen(BuildContext context, String id) => context.findAncestorStateOfType<TimelineViewState>()!.isOpen(id);

/// 点一下展开或收起的一行，[id] 为 null 时不能展开。
class _Header extends StatelessWidget {
  const _Header({required this.id, required this.children, this.compact = false});

  final String? id;
  final List<Widget> children;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final id = this.id;
    return Semantics(
      expanded: id == null ? null : _isOpen(context, id),
      child: InkWell(
        borderRadius: TenonRadius.md,
        onTap: id == null ? null : () => context.findAncestorStateOfType<TimelineViewState>()!.toggle(context, id),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? context.sizes.stepRow : 44),
          child: Row(spacing: 9, children: children),
        ),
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
          decoration: BoxDecoration(color: colors.code, borderRadius: TenonRadius.md),
          child: SingleChildScrollView(
            reverse: true,
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: SizedBox(
              width: double.infinity,
              child: Text(full ? text : tail(text, _limit).trimRight(), style: context.sizes.code(colors.textPrimary)),
            ),
          ),
        ),
        if (!full && text.length > _limit)
          Text(Strings.of(context).outputTruncated, style: context.sizes.meta(colors.textTertiary)),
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
