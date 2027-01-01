import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/appearance.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/session_images.dart';
import '../state/shell.dart';
import '../state/timeline.dart';
import 'brief.dart';
import 'choose.dart';
import 'files_page.dart';
import 'fold.dart';
import 'found_mark.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'markdown.dart';
import 'reply_view.dart';
import 'reply_card.dart';
import 'request_rows.dart';
import 'run_mark.dart';
import 'runtime_info.dart';
import 'session_page.dart';
import 'session_picture.dart';
import 'theme.dart';
import 'timeline_view.dart';
import 'tokens.gen.dart';

part 'tenon_tools.dart';

const _chipSize = 18.0;
const _fileKinds = [ToolKind.edit, ToolKind.delete, ToolKind.move];

enum StepAction { edit, execute, read, other }

/// 收起时的一个动作。[text] 是完整说法，读屏时用。
typedef StepGroup = ({StepAction action, int count, String text, List<DiffContent> diffs});

/// 把做完的步骤按动作合并，固定按改、运行、看、其他的顺序。
List<StepGroup> stepGroups(Strings strings, List<SessionItem> steps) {
  final kinds = <ToolKind, List<ToolItem>>{};
  final named = <String, int>{};
  for (final step in steps.whereType<ToolItem>().where((step) => !_isRunning(step))) {
    if (_tenonLabel(strings, step) case final label?) {
      named[label] = (named[label] ?? 0) + 1;
    } else {
      final kind = switch (step.kind) {
        ToolKind.think || ToolKind.switchMode => ToolKind.other,
        final kind => kind,
      };
      // 失败和取消的编辑没有改动文件，只计入失败数。
      if (_fileKinds.contains(kind) && step.status != ItemStatus.completed) continue;
      (kinds[kind] ??= []).add(step);
    }
  }
  final edited = [for (final kind in _fileKinds) ...?kinds[kind]];
  final reads = _fileCount(kinds[ToolKind.read] ?? const []);
  int times(ToolKind kind) => kinds[kind]?.length ?? 0;
  String? count(ToolKind kind, int n) => n > 0 ? strings.stepCount(kind.value, n) : null;
  StepGroup group(StepAction action, int count, List<String?> texts, [List<DiffContent> diffs = const []]) =>
      (action: action, count: count, text: texts.nonNulls.join(' · '), diffs: diffs);
  return [
    group(
      StepAction.edit,
      _fileCount(edited),
      [
        for (final kind in _fileKinds)
          if (kinds[kind] case final done?) _filesText(strings, kind, done),
      ],
      [for (final step in edited) ...step.content.whereType<DiffContent>()],
    ),
    group(StepAction.execute, times(ToolKind.execute), [count(ToolKind.execute, times(ToolKind.execute))]),
    group(StepAction.read, reads + times(ToolKind.search) + times(ToolKind.fetch), [
      count(ToolKind.read, reads),
      for (final kind in const [ToolKind.search, ToolKind.fetch]) count(kind, times(kind)),
    ]),
    group(StepAction.other, named.values.fold(times(ToolKind.other), (sum, n) => sum + n), [
      for (final MapEntry(:key, :value) in named.entries) value > 1 ? strings.stepTimes(key, value) : key,
      count(ToolKind.other, times(ToolKind.other)),
    ]),
  ].where((group) => group.count > 0).toList();
}

/// 同一个文件只算一次，没给路径的每次算一个。
int _fileCount(List<ToolItem> tools) =>
    tools.expand(_pathsOf).toSet().length + tools.where((tool) => _pathsOf(tool).isEmpty).length;

/// “编辑了 a.dart、b.dart 及另外 2 个文件”。
String _filesText(Strings strings, ToolKind kind, List<ToolItem> done) {
  final paths = done.expand(_pathsOf).toSet();
  if (paths.isEmpty) return strings.stepCount(kind.value, done.length);
  final names = paths.take(2).map((path) => path.split('/').last).join(strings.listSeparator);
  return strings.stepFiles(paths.length > 2 ? strings.moreFiles(paths.length - 2, names) : names, kind.value);
}

/// 改完文件的一步写成“编辑了 a.dart +3 −1”，其他步骤返回 null。
TextSpan? _editedText(BuildContext context, SessionItem step) {
  if (step is! ToolItem || step.status != ItemStatus.completed || !_fileKinds.contains(step.kind)) return null;
  final diffs = step.content.whereType<DiffContent>().toList();
  return TextSpan(
    children: [
      TextSpan(text: _filesText(Strings.of(context), step.kind, [step])),
      if (diffs.isNotEmpty) _diffCount(context, diffs, prefix: ' '),
    ],
  );
}

/// 连续的思考和工具调用。多于一步时合成一行摘要，点开后逐条列出。
class StepsRow extends StatelessWidget {
  const StepsRow(this.id, this.steps, this.timeline, {super.key});

  final String id;
  final List<SessionItem> steps;
  final Timeline timeline;

  @override
  Widget build(BuildContext context) {
    final current = steps.where(_isRunning).lastOrNull;
    // 两步之间没有正在做的，但这一段还会继续。
    final live = current != null || timeline.liveSteps == id ? _LiveStep(current, steps, timeline) : null;
    if (steps.length == 1) {
      final step = steps.single;
      return FoundMark.wrap(
        context,
        step,
        _Step(step, timeline, standalone: true, summary: _editedText(context, step), live: live),
      );
    }
    final strings = Strings.of(context);
    final colors = context.colors;
    final failed = steps.where((step) => _statusOf(step) == ItemStatus.failed && !timeline.denied(step)).length;
    final failures = failed > 0 ? strings.stepsFailed(failed) : null;
    final tools = steps.whereType<ToolItem>();
    // 只有一次工具调用时写成文字。
    final step = tools.singleOrNull;
    final groups = live == null && step == null ? stepGroups(strings, steps) : const <StepGroup>[];
    final foldId = 'steps:$id';
    final open = _isOpen(context, foldId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FoldRow(
          id: foldId,
          step: true,
          leading:
              live?.mark(context) ??
              (groups.isEmpty ? ToolChip(_kindOf(step ?? tools.lastOrNull ?? steps.last)) : null),
          title: live != null
              ? Text.rich(live.title(context), maxLines: 1, overflow: TextOverflow.ellipsis)
              : groups.isNotEmpty
              ? _StepGroups(groups, failures)
              : Text.rich(
                  TextSpan(
                    children: [
                      if (step != null) ...[
                        if (_editedText(context, step) case final edited?)
                          edited
                        else ...[
                          if (_tenonLabel(strings, step) == null)
                            TextSpan(text: '${strings.stepKind(_kindOf(step).value)} '),
                          TextSpan(text: _stepTitle(strings, step, _tenonView(context, step, timeline))),
                        ],
                        if (failures != null) TextSpan(text: ' · $failures'),
                      ] else
                        TextSpan(text: failures ?? strings.stepsThought),
                    ],
                  ),
                  maxLines: open ? null : 1,
                  overflow: open ? null : TextOverflow.ellipsis,
                  style: context.sizes.steps(colors.textSecondary),
                ),
          trailing: live?.trailing ?? [?_took(timeline.elapsedOf(steps))],
        ),
        Fold(
          open: open,
          builder: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final step in steps) FoundMark.wrap(context, step, _Step(step, timeline, rail: step != steps.last)),
            ],
          ),
        ),
      ],
    );
  }
}

/// 过程行还没做完时怎么写：[step] 是正在做的一步，两步之间为 null。[steps] 是整段。
class _LiveStep {
  const _LiveStep(this.step, this.steps, this.timeline);

  final SessionItem? step;
  final List<SessionItem> steps;
  final Timeline timeline;

  bool get _awaiting => switch (step) {
    final step? => timeline.awaiting(step),
    null => false,
  };

  Widget mark(BuildContext context) => SizedBox.square(
    dimension: _chipSize,
    child: Center(
      child: RunMark(
        !RequestScope.of(context).live
            ? RunState.stale
            : _awaiting
            ? RunState.waiting
            : runState(step),
      ),
    ),
  );

  TextSpan title(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final verb = context.sizes.steps(colors.textPrimary, weight: FontWeight.w500);
    final step = this.step;
    if (step == null) return TextSpan(text: strings.working, style: verb);
    final named = _tenonLabel(strings, step) != null;
    final title = _stepTitle(strings, step, _tenonView(context, step, timeline));
    final kind = _kindOf(step);
    return TextSpan(
      children: [
        if (_awaiting)
          TextSpan(
            text: '${strings.stepAwaiting} ',
            style: context.sizes.steps(colors.waiting, weight: FontWeight.w600),
          )
        else if (!named)
          TextSpan(text: '${strings.stepDoing(kind.value)} ', style: verb),
        if (step is ToolItem)
          TextSpan(
            text: title,
            style: named && !_awaiting
                ? verb
                : const {ToolKind.search, ToolKind.other}.contains(kind)
                ? context.sizes.steps(colors.textSecondary)
                : context.sizes.code(colors.textSecondary),
          ),
      ],
    );
  }

  List<Widget> get trailing => [if (!_awaiting) _Running(step, timeline.sinceOf(steps))];
}

/// 正在做的一步是哪种状态，两步之间算思考。
RunState runState(SessionItem? step) => switch (step) {
  ToolItem(title: 'wait_agent') || SubagentItem() => RunState.agent,
  ToolItem() => RunState.tool,
  _ => RunState.thinking,
};

/// 没有写在过程行里时，这一轮正在做什么。
String activityText(Strings strings, SessionItem? item) => switch (item) {
  ToolItem() => _tenonLabel(strings, item) ?? '${strings.stepDoing(item.kind.value)} ${stepDetail(strings, item)}',
  ReasoningItem() => strings.stepDoing(ToolKind.think.value),
  AgentMessageItem() => strings.replying,
  SubagentItem() => strings.subagentWorking,
  CompactionItem(:final status) => strings.compaction(status.value),
  _ => strings.working,
};

/// 合并后的过程行：纯图标无胶囊直排，图标 + 文字在左侧排图标、右侧跟摘要文字。
class _StepGroups extends StatelessWidget {
  const _StepGroups(this.groups, this.failures);

  static const _sepGap = 6.0;
  static const _inner = 3.0;

  final List<StepGroup> groups;
  final String? failures;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = context.sizes.steps(colors.textSecondary);
    final dotStyle = style.copyWith(color: colors.textTertiary.withValues(alpha: 0.45));
    final failStyle = style.copyWith(color: colors.error);
    final failed = failures == null ? null : TextSpan(text: failures, style: failStyle);
    final semantic = [for (final group in groups) group.text, ?failures].join(' · ');

    if (colors.stepStyle == StepsStyle.text) {
      return Semantics(
        label: semantic,
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: SpaceTokens.space8,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: SpaceTokens.space4,
              children: [for (final group in groups) StepActionIcon(group.action)],
            ),
            Flexible(
              child: Text.rich(
                TextSpan(
                  style: style,
                  children: [
                    for (final (index, group) in groups.indexed) ...[
                      if (index > 0) TextSpan(text: ' · ', style: dotStyle),
                      TextSpan(text: group.text),
                      if (group.diffs.isNotEmpty) _diffCount(context, group.diffs, prefix: ' ', style: style),
                    ],
                    if (failed != null) ...[
                      TextSpan(text: ' · ', style: dotStyle),
                      failed,
                    ],
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
    }

    // 只做一次的不写次数。
    TextSpan? label(StepGroup group, bool lines) => group.count == 1 && (!lines || group.diffs.isEmpty)
        ? null
        : TextSpan(
            style: style,
            children: [
              if (group.count > 1) ...[
                TextSpan(
                  text: '×',
                  style: TextStyle(color: colors.textTertiary),
                ),
                TextSpan(text: '${group.count}'),
              ],
              if (lines && group.diffs.isNotEmpty)
                _diffCount(context, group.diffs, prefix: group.count > 1 ? ' ' : '', style: style),
            ],
          );

    double measure(TextSpan span) {
      final painter = TextPainter(
        text: TextSpan(style: DefaultTextStyle.of(context).style, children: [span]),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final iconWidth = colors.toolIcons == ToolIconStyle.colorHalo ? _chipSize : 15.0;
    final sepWidth = _sepGap * 2 + measure(TextSpan(text: '·', style: dotStyle));

    double width(List<StepGroup> groups, bool lines, TextSpan? failed) =>
        sepWidth * (groups.length - 1) +
        (failed == null ? 0 : sepWidth + measure(failed)) +
        groups.fold(0, (sum, group) {
          final text = label(group, lines);
          return sum + iconWidth + (text == null ? 0 : _inner + measure(text));
        });

    final main = groups.length > 1 ? groups.where((group) => group.action != StepAction.other).toList() : groups;
    final choices = [(groups, true, failed), (groups, false, failed), (groups, false, null), (main, false, null)];
    return Semantics(
      label: semantic,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final (shown, lines, failed) = choices.firstWhere(
            (choice) => width(choice.$1, choice.$2, choice.$3) <= bounds.maxWidth,
            orElse: () => choices.last,
          );
          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, group) in shown.indexed) ...[
                  if (index > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: _sepGap),
                      child: Text('·', style: dotStyle),
                    ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      StepActionIcon(group.action),
                      if (label(group, lines) case final text?)
                        Padding(
                          padding: const EdgeInsets.only(left: _inner),
                          child: Text.rich(text),
                        ),
                    ],
                  ),
                ],
                if (failed != null) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: _sepGap),
                    child: Text('·', style: dotStyle),
                  ),
                  Text.rich(failed),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 收起摘要里的四个动作图标，跟随外观里选的工具图标预设。
class StepActionIcon extends StatelessWidget {
  const StepActionIcon(this.action, {super.key, this.style});

  final StepAction action;
  final ToolIconStyle? style;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (icon, color) = switch (action) {
      StepAction.edit => (LineIcons.pencilSimple, colors.toolEdit),
      StepAction.execute => (LineIcons.terminalWindow, colors.toolExec),
      StepAction.read => (LineIcons.eye, colors.toolRead),
      StepAction.other => (LineIcons.wrench, colors.toolOther),
    };
    return _toolGlyph(colors, icon, color, style: style ?? colors.toolIcons, compact: true);
  }
}

ToolKind _kindOf(SessionItem step) => step is ToolItem ? step.kind : ToolKind.think;

ItemStatus _statusOf(SessionItem step) => step is ToolItem ? step.status : (step as ReasoningItem).status;

bool _isRunning(SessionItem step) => const {ItemStatus.pending, ItemStatus.running}.contains(_statusOf(step));

/// 只改显示文字。目录来自会话所在的电脑，主目录也按路径本身识别。
String displayPath(String path, String? root, {int? line}) {
  final file = path.replaceAll(r'\', '/');
  final dir = root?.replaceAll(r'\', '/').replaceFirst(RegExp(r'/$'), '');
  final windows = RegExp(r'^[a-zA-Z]:/').hasMatch(file);
  bool starts(String value, String prefix) =>
      windows ? value.toLowerCase().startsWith(prefix.toLowerCase()) : value.startsWith(prefix);
  String short() {
    if (dir != null && !file.split('/').contains('..')) {
      if (starts(file, '$dir/')) return file.substring(dir.length + 1);
      final task = RegExp(r'^(.*-tasks/[^/]+)/(.+)$').firstMatch(file);
      if (task != null && (starts(dir, '${task[1]}/') || starts(file, '$dir-tasks/'))) return task[2]!;
    }
    return file.replaceFirst(RegExp(r'^(?:/(?:Users|home)|[a-z]:/Users)/[^/]+(?=/|$)', caseSensitive: false), '~');
  }

  return line == null ? short() : '${short()}:$line';
}

List<String> _pathsOf(ToolItem tool) {
  final diffs = tool.content.whereType<DiffContent>();
  return {
    if (diffs.isNotEmpty)
      for (final diff in diffs) diff.path
    else
      for (final location in tool.locations) location.path,
  }.toList();
}

/// 思考的第一行作标题，其余是正文。[repeats] 表示第一行本身就是正文的开头，不是单独的标题。
({String title, String body, bool repeats}) _thought(Strings strings, String text) {
  final all = text.trim();
  final first = firstLine(all);
  if (strings.replyTitle(all) case final title?) return (title: title, body: all, repeats: true);
  final title = md.Document(
    encodeHtml: false,
    inlineSyntaxes: [CodexMarkerSyntax(summary: true)],
  ).parseInline(first).map((node) => node.textContent).join().replaceAll(RegExp(r'^[#*\s]+|\*\*|\*+$'), '');
  final rest = all.substring(first.length).trim();
  final heading = RegExp(r'^(?:#+\s.*|\*\*[^*]+\*\*)\s*$').hasMatch(first);
  // 一句话在标题里就能看全，更长的才留作正文。
  final repeats = !heading && (rest.isNotEmpty || title.length > 80);
  return (title: title, body: repeats ? all : rest, repeats: repeats);
}

/// 这一步的对象：命令、文件名、查询词、Tenon 工具的说法或标题。
String stepDetail(Strings strings, SessionItem step) {
  if (step is ReasoningItem) return _thought(strings, step.text).title;
  if (_tenonLabel(strings, step) case final label?) return label;
  final ToolItem(:kind, :title, :command, :rawInput) = step as ToolItem;
  if (kind == ToolKind.execute) return commandTitle(unwrapShell(command ?? title));
  if (kind == ToolKind.search || kind == ToolKind.fetch) {
    // 标题常常只有工具名，输入里有查询词或网址时用它。
    if (rawInput is Map) {
      for (final key in const ['pattern', 'query', 'url', 'keyword', 'command']) {
        if (_string(rawInput[key]) case final text?) return text;
      }
    }
    return title;
  }
  final files = [for (final path in _pathsOf(step)) path.split(RegExp(r'[/\\]')).last];
  return files.isEmpty ? title : files.join(', ');
}

/// 过程行首行标题的实际行高，和行高一起决定首行图标、箭头与竖线的垂直居中位置。
double stepLineHeight(BuildContext context) {
  final style = context.sizes.steps(context.colors.textSecondary);
  return MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
}

/// 过程行首行锚点高度（图标、折叠箭头、用时和竖线均以此居中）。
double stepAnchorHeight(double rowHeight, double lineHeight) => max(rowHeight, lineHeight);

/// 过程行首行文字相对行顶的内边距，确保单行与多行的第一行均精确居中对齐图标。
double stepTopInset(double rowHeight, double lineHeight) => max(0.0, (stepAnchorHeight(rowHeight, lineHeight) - lineHeight) / 2);

class _Step extends StatelessWidget {
  const _Step(this.step, this.timeline, {this.rail = false, this.standalone = false, this.summary, this.live});

  final TextSpan? summary;

  /// 单独成行又没做完时，标题、图标和用时用它的。
  final _LiveStep? live;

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
    final view = _tenonView(context, step, timeline);
    final sections = view?.sections ?? _sections(context, step);
    final open = _isOpen(context, step.id);
    final live = this.live;
    final titleOnly = sections.isEmpty;
    // 展开后正文里就有全文时，标题不重复。无详情的步骤在收起态限一行，点击展开看全文。
    final repeats = step is ToolItem ? step.command != null : _thought(strings, (step as ReasoningItem).text).repeats;
    final full = open && !repeats;
    final detail = _stepTitle(strings, step, view);
    final file =
        step is ToolItem &&
            view == null &&
            !const {ToolKind.execute, ToolKind.search, ToolKind.fetch, ToolKind.delete}.contains(kind)
        ? _pathsOf(step).singleOrNull
        : null;
    final title = live != null
        ? live.title(context)
        : summary != null && !open
        ? TextSpan(style: context.sizes.steps(colors.textSecondary), children: [summary!])
        : standalone && step is ReasoningItem
        ? TextSpan(
            text: [strings.stepKind(kind.value), if (detail.isNotEmpty) detail].join(' · '),
            style: context.sizes.steps(colors.textSecondary),
          )
        : TextSpan(
            children: [
              // 和命令接在一起写，换行后命令能用整行的宽度。
              if (awaiting)
                TextSpan(
                  text: '${strings.stepAwaiting} ',
                  style: context.sizes.steps(colors.waiting, weight: FontWeight.w600),
                )
              else if (_tenonLabel(strings, step) == null)
                TextSpan(
                  text: '${strings.stepKind(kind.value)} ',
                  style: context.sizes.steps(colors.textBody, weight: FontWeight.w600),
                ),
              TextSpan(
                text: detail,
                style: const {ToolKind.search, ToolKind.think, ToolKind.other}.contains(kind)
                    ? context.sizes.steps(colors.textSecondary)
                    : context.sizes.code(colors.textSecondary),
              ),
            ],
          );
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FoldRow(
          id: sections.isEmpty ? null : step.id,
          onTap: titleOnly ? null : view?.jump,
          compact: !standalone,
          leading: live?.mark(context) ?? ToolChip(kind, failed: failed),
          step: true,
          insetTitle: !titleOnly,
          title: titleOnly
              ? _titleOnly(context, step.id, title, open, view?.jump, compact: !standalone)
              : Text.rich(title, maxLines: full ? null : 1, overflow: full ? null : TextOverflow.ellipsis),
          trailing: [
            if (diffs.isNotEmpty &&
                (summary == null || open) &&
                (!standalone || !failed && status != ItemStatus.cancelled))
              DiffCount(diffs),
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
            if (file != null && step is ToolItem)
              ?fileButton(
                context,
                file,
                line: step.locations.where((l) => l.path == file).firstOrNull?.line,
                compact: true,
              ),
            if (live != null)
              ...live.trailing
            else if (!_isRunning(step))
              ?_took(timeline.elapsedOf([step]))
            else if (!awaiting)
              _Running(step, timeline.sinceOf([step])),
          ],
        ),
        Fold(
          open: sections.isNotEmpty && open,
          builder: (_) => Padding(
            padding: const EdgeInsets.only(left: _chipSize + SpaceTokens.space8, bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: sections),
          ),
        ),
      ],
    );
    if (!rail) return column;
    final anchorHeight = stepAnchorHeight(context.sizes.stepRow, stepLineHeight(context));
    return CustomPaint(painter: _Rail(colors.borderSubtle, anchorHeight), child: column);
  }

  // 没有详情时，收起态限一行，只有放不下才给展开入口；展开后箭头和按钮仍对齐首行。
  Widget _titleOnly(
    BuildContext context,
    String id,
    TextSpan title,
    bool open,
    VoidCallback? jump, {
    required bool compact,
  }) => LayoutBuilder(
    builder: (context, bounds) {
      final rowHeight = compact ? context.sizes.stepRow : 44.0;
      final lineHeight = stepLineHeight(context);
      final topInset = stepTopInset(rowHeight, lineHeight);
      final painter = TextPainter(
        text: title,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout(maxWidth: max(0, bounds.maxWidth - (jump == null ? 0 : FoldRow._caretWidth)));
      final overflow = painter.didExceedMaxLines;
      painter.dispose();
      if (!overflow) {
        final text = Text.rich(title, maxLines: 1, overflow: TextOverflow.ellipsis);
        if (jump == null) {
          return Padding(padding: EdgeInsets.symmetric(vertical: topInset), child: text);
        }
        return InkWell(
          borderRadius: TenonRadius.md,
          onTap: jump,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: topInset),
            child: Row(
              spacing: FoldRow._caretGap,
              children: [
                Flexible(child: text),
                SizedBox(
                  height: lineHeight,
                  child: Center(
                    child: FoldCaret(false, size: FoldRow._caretSize, color: context.colors.textTertiary),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return Semantics(
        expanded: open,
        child: InkWell(
          borderRadius: TenonRadius.md,
          onTap: () => context.findAncestorStateOfType<TimelineViewState>()!.toggle(context, id),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: topInset),
            child: Row(
              spacing: FoldRow._caretGap,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: Text.rich(title, maxLines: open ? null : 1, overflow: open ? null : TextOverflow.ellipsis),
                ),
                SizedBox(
                  height: lineHeight,
                  child: Center(
                    child: FoldCaret(open, size: FoldRow._caretSize, color: context.colors.textTertiary),
                  ),
                ),
                if (jump != null)
                  SizedBox(
                    height: lineHeight,
                    child: Center(
                      child: IconButton(
                        tooltip: Strings.of(context).openTask,
                        onPressed: jump,
                        style: IconButton.styleFrom(
                          fixedSize: const Size(36, 36),
                          minimumSize: Size.zero,
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: LineIcon(LineIcons.arrowSquareOut, size: 16, color: context.colors.textTertiary),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  static List<Widget> _sections(BuildContext context, SessionItem step) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final note = context.sizes.meta(colors.textTertiary);
    if (step is ReasoningItem) {
      final body = _thought(strings, step.text).body;
      return [if (body.isNotEmpty) MarkdownText(body, id: step.id, small: true)];
    }
    final ToolItem(:kind, :command, :cwd, :output, :exitCode, :content, :locations, :rawInput) = step as ToolItem;
    final RequestScope(conversation: Conversation(:ordinary), :directory) = RequestScope.of(context);
    String preview(String text) {
      if (step.outputTruncated != true || text.runes.length != 1024) return text;
      return '${String.fromCharCodes(text.runes.take(512))}\n…\n${String.fromCharCodes(text.runes.skip(512))}';
    }

    final hasDiff = content.any((item) => item is DiffContent);
    final severalFiles = hasDiff && _pathsOf(step).length > 1;
    final images = step.status == ItemStatus.completed && RequestScope.of(context).conversation.images.supported;
    final embedded = content.whereType<RefContent>().any((item) => item.uri.startsWith('tenon-image:'));
    final path = locations.singleOrNull?.path;
    final own = tenonToolName(step) != null;
    if (own && step.outputTruncated == true) return [];
    final markdown = content.whereType<MarkdownContent>().map((item) => item.text).where((text) => text.isNotEmpty);
    final outputs = [
      if (output != null && output.isNotEmpty && (kind == ToolKind.execute || markdown.isEmpty)) preview(output),
      for (final text in markdown) preview(text),
    ];
    // 搜索词和网址在标题里。第三方工具和基础中继保留输入，放到可读结果后面。
    if (!own && rawInput != null && (ordinary || kind == ToolKind.other)) {
      outputs.add(const JsonEncoder.withIndent('  ').convert(rawInput));
    }
    return [
      if (images &&
          kind == ToolKind.read &&
          !embedded &&
          path != null &&
          (step.title == 'image_view' || imagePath.hasMatch(path)))
        SessionPicture(name: path.split(RegExp(r'[/\\]')).last, itemId: step.id),
      if (!hasDiff)
        for (final ToolLocation(:path, :line) in locations)
          Row(
            children: [
              Expanded(
                child: Text(displayPath(path, directory, line: line), style: note),
              ),
              if (kind != ToolKind.delete && (locations.length > 1 || kind == ToolKind.search))
                ?fileButton(context, path, line: line, compact: true),
            ],
          ),
      if (command != null || outputs.isNotEmpty)
        _Block(step.id, command: command == null ? null : unwrapShell(command), outputs: outputs),
      if (step.outputTruncated == true) Text(strings.relayClipped, style: note),
      if (cwd != null && directory != null && cwd != directory)
        Text(strings.approvalCwd(displayPath(cwd, directory)), style: note),
      if (exitCode != null && exitCode != 0) Text(strings.exitCode(exitCode), style: note),
      for (final (index, item) in content.indexed)
        if (item is DiffContent)
          // 只改了一个文件时，增减行数已经写在上面。
          DiffView(
            item,
            count: content.length > 1,
            openFile: kind != ToolKind.delete && severalFiles
                ? fileButton(
                    context,
                    item.path,
                    line: locations.where((l) => l.path == item.path).firstOrNull?.line,
                    compact: true,
                  )
                : null,
          )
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
            Fold(
              open: !folded || _isOpen(context, foldId),
              builder: (_) => text(command, first: !folded, output: false),
            ),
          ],
        ),
      for (final (index, output) in outputs.indexed)
        text(tail(output, _limit).trimRight(), first: command == null && index == 0),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        ReplyBlock(
          field: true,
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
                  icon: LineIcon(LineIcons.copy, size: 18, color: colors.textTertiary),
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

/// 没结束的一步的用时，两步之间 [step] 为 null。断线时只知道上次同步时还没结束。
class _Running extends StatelessWidget {
  const _Running(this.step, this.since);

  final SessionItem? step;

  /// 从什么时候开始计时，合并的几步从整段算起。
  final int? since;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    if (!RequestScope.of(context).live) {
      return LineIcon(LineIcons.cloudSlash, size: 16, color: colors.textTertiary, semanticLabel: strings.workingStale);
    }
    if (step case final step? when _statusOf(step) == ItemStatus.pending) {
      return Text(strings.itemStatus('pending'), style: context.sizes.meta(colors.textTertiary));
    }
    final since = this.since;
    if (since == null) return const SizedBox();
    return StreamBuilder(
      stream: Stream<void>.periodic(const Duration(seconds: 1)),
      builder: (_, _) => _took(DateTime.now().millisecondsSinceEpoch - since) ?? const SizedBox(),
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
    return Text(text, style: context.sizes.steps(context.colors.textTertiary));
  }
}

/// 从这一步的图标连到下一步的竖线。
class _Rail extends CustomPainter {
  const _Rail(this.color, this.height);

  final Color color;
  final double height;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawLine(
    Offset(_chipSize / 2, (height + _chipSize) / 2),
    Offset(_chipSize / 2, size.height + (height - _chipSize) / 2),
    Paint()
      ..color = color
      ..strokeWidth = 1.5,
  );

  @override
  bool shouldRepaint(_Rail old) => old.color != color || old.height != height;
}

Widget _toolGlyph(
  TenonColors colors,
  LineIconData icon,
  Color tone, {
  required ToolIconStyle style,
  bool failed = false,
  bool compact = false,
}) {
  final color = failed
      ? colors.toolFail
      : style.colored
      ? tone
      : colors.textSecondary;
  if (style == ToolIconStyle.colorHalo) {
    return Container(
      width: _chipSize,
      height: _chipSize,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.15)),
      child: Center(child: LineIcon(icon, size: 12, color: color)),
    );
  }
  final glyph = switch (style) {
    ToolIconStyle.colorDuotone => LineIcon(icon, size: 15, color: color, selected: true),
    ToolIconStyle.graySolid || ToolIconStyle.colorSolid => LineIcon(icon, size: 14, color: color, solid: true),
    ToolIconStyle.grayLine || ToolIconStyle.colorHalo => LineIcon(icon, size: 14, color: color),
  };
  return compact ? glyph : SizedBox.square(dimension: _chipSize, child: Center(child: glyph));
}

/// 工具图标，5 种预设由外观设置决定，收起与展开共用。
class ToolChip extends StatelessWidget {
  const ToolChip(this.kind, {super.key, this.failed = false, this.style, this.compact = false});

  final ToolKind kind;
  final bool failed;
  final ToolIconStyle? style;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (icon, color) = switch (kind) {
      ToolKind.read => (LineIcons.fileText, colors.toolRead),
      ToolKind.edit => (LineIcons.pencilSimple, colors.toolEdit),
      ToolKind.delete => (LineIcons.fileX, colors.toolEdit),
      ToolKind.move => (LineIcons.folderOpen, colors.toolEdit),
      ToolKind.search => (LineIcons.magnifyingGlass, colors.toolSearch),
      ToolKind.fetch => (LineIcons.globe, colors.toolRead),
      ToolKind.execute => (LineIcons.terminalWindow, colors.toolExec),
      ToolKind.think => (LineIcons.lightbulb, colors.toolThink),
      ToolKind.switchMode => (LineIcons.arrowsLeftRight, colors.toolOther),
      ToolKind.other => (LineIcons.wrench, colors.toolOther),
    };
    return _toolGlyph(colors, icon, color, style: style ?? colors.toolIcons, failed: failed, compact: compact);
  }
}

bool _isOpen(BuildContext context, String id) => context.findAncestorStateOfType<TimelineViewState>()!.isOpen(id);

/// 点一下展开或收起的一行，箭头跟在文字后面。[id] 为 null 时不能展开，没有箭头。
class FoldRow extends StatelessWidget {
  static const _caretSize = 16.0;
  static const _caretGap = 6.0;
  static const _caretWidth = _caretGap + _caretSize;

  const FoldRow({
    super.key,
    required this.id,
    this.leading,
    required this.title,
    this.trailing = const [],
    this.compact = false,
    this.step = false,
    this.insetTitle = true,
    this.onTap,
  });

  final String? id;
  final Widget? leading;
  final Widget title;

  /// 过程行收起时要给右侧状态、文件按钮和用时留出一行。
  final bool step;

  /// 为 true 时由 [FoldRow] 给过程行标题加首行对齐内边距；调用方自行处理点击区域时可关闭。
  final bool insetTitle;
  final List<Widget> trailing;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final id = this.id;
    final open = id != null && _isOpen(context, id);
    final rowHeight = compact ? context.sizes.stepRow : 44.0;
    final lineHeight = step ? stepLineHeight(context) : 0.0;
    final anchorHeight = step ? stepAnchorHeight(rowHeight, lineHeight) : rowHeight;
    final topInset = step && insetTitle ? stepTopInset(rowHeight, lineHeight) : 0.0;
    final linked = step && compact;
    return Semantics(
      expanded: id == null ? null : open,
      child: InkWell(
        borderRadius: TenonRadius.md,
        onTap:
            onTap ??
            (id == null ? null : () => context.findAncestorStateOfType<TimelineViewState>()!.toggle(context, id)),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: anchorHeight),
          child: LayoutBuilder(
            builder: (context, bounds) => Row(
              spacing: step ? SpaceTokens.space8 : 9,
              crossAxisAlignment: step ? CrossAxisAlignment.start : CrossAxisAlignment.center,
              children: [
                // 过程行单行与多行展开时，左侧图标始终对齐第一行中央，与前后竖线相接。
                if (step && leading != null)
                  SizedBox(
                    width: _chipSize,
                    height: anchorHeight,
                    child: Center(child: leading),
                  )
                else if (linked)
                  SizedBox(width: _chipSize, height: anchorHeight)
                else
                  ?leading,
                Expanded(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: anchorHeight),
                    child: Row(
                      spacing: _caretGap,
                      crossAxisAlignment: step ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                      children: [
                        Flexible(
                          child: topInset > 0
                              ? Padding(padding: EdgeInsets.symmetric(vertical: topInset), child: title)
                              : title,
                        ),
                        if (id != null || onTap != null)
                          step
                              ? SizedBox(
                                  height: anchorHeight,
                                  child: Center(
                                    child: FoldCaret(open, size: _caretSize, color: context.colors.textTertiary),
                                  ),
                                )
                              : FoldCaret(open, size: _caretSize, color: context.colors.textTertiary),
                      ],
                    ),
                  ),
                ),
                if (step && !open && trailing.isNotEmpty)
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: anchorHeight, maxWidth: bounds.maxWidth * 2 / 3),
                    child: DefaultTextStyle.merge(
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: SpaceTokens.space4,
                        children: [
                          for (final item in trailing)
                            if (item is IconButton) item else Flexible(child: item),
                        ],
                      ),
                    ),
                  )
                else if (trailing.isNotEmpty)
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: step ? anchorHeight : 0, maxWidth: bounds.maxWidth / 2),
                    child: Wrap(
                      spacing: 8,
                      runAlignment: WrapAlignment.center,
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
      decoration: replyBlock(context),
      child: Text(text, style: context.sizes.code(colors.textPrimary)),
    );
  }
}

TextSpan _diffCount(BuildContext context, List<DiffContent> diffs, {String prefix = '', TextStyle? style}) {
  final colors = context.colors;
  int sum(int Function(DiffContent) count) => diffs.fold(0, (total, diff) => total + count(diff));
  final plus = sum((diff) => diff.additions);
  final minus = sum((diff) => diff.deletions);
  return TextSpan(
    style: style ?? context.sizes.code(colors.textTertiary),
    children: [
      if (plus > 0)
        TextSpan(
          text: '$prefix+$plus',
          style: TextStyle(color: colors.success),
        ),
      if (minus > 0)
        TextSpan(
          text: "${plus > 0 ? ' ' : prefix}−$minus",
          style: TextStyle(color: colors.error),
        ),
    ],
  );
}

class DiffCount extends StatelessWidget {
  const DiffCount(this.diffs, {super.key});

  final List<DiffContent> diffs;

  @override
  Widget build(BuildContext context) => Text.rich(_diffCount(context, diffs));
}

/// 一个文件的补丁。审批标出新文件，汇总卡已有路径和行数。
class DiffView extends StatelessWidget {
  const DiffView(this.diff, {super.key, this.openFile, this.full = false, this.count = true, this.header = true});

  final DiffContent diff;
  final Widget? openFile;
  final bool full;
  final bool count;
  final bool header;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final lines = diffLines(diff);
    final note = context.sizes.meta(colors.textTertiary);
    final body = [
      if (lines.isNotEmpty) _DiffLines(lines, full: full),
      if (diff.truncated) Text(strings.diffTruncated, style: note),
    ];
    if (!header) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: body);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: SpaceTokens.space4,
      children: [
        Row(
          spacing: SpaceTokens.space8,
          children: [
            Expanded(child: Text(displayPath(diff.path, RequestScope.of(context).directory), style: note)),
            if (full && diff.oldText == '') Text(strings.newFile, style: note),
            if (count) DiffCount([diff]),
            ?openFile,
          ],
        ),
        ...body,
      ],
    );
  }
}

/// 每行带行号，新增和删除的整行铺底色。
class _DiffLines extends StatelessWidget {
  const _DiffLines(this.lines, {required this.full});

  final bool full;

  final List<DiffLine> lines;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final style = context.sizes.code(colors.textPrimary);
    final digits = lines.map((line) => '${line.number ?? ''}'.length).reduce(max);
    final height = MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    // 短补丁直接排版，长补丁按可见区分段排版，保留横向滚动和整行底色。
    const page = 16;
    if (full || lines.length <= page) return _block(context, lines, digits, height);
    return SizedBox(
      height: height * 12,
      child: ListView.builder(
        primary: false,
        padding: EdgeInsets.zero,
        itemCount: (lines.length / page).ceil(),
        itemBuilder: (context, index) =>
            _block(context, lines.sublist(index * page, min(lines.length, (index + 1) * page)), digits, height),
      ),
    );
  }

  Widget _block(BuildContext context, List<DiffLine> lines, int digits, double height) {
    final colors = context.colors;
    final style = context.sizes.code(colors.textPrimary);
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: replyBlock(context),
      child: CustomPaint(
        painter: _Stripes([
          for (final line in lines)
            switch (line.mark) {
              '+' => colors.successSurface,
              '-' => colors.errorSurface,
              _ => null,
            },
        ], height: height),
        // 底色铺满整行，横向滚动只移动左右留白之间的代码。
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space12, vertical: _Stripes.top),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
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
    );
  }
}

class _Stripes extends CustomPainter {
  const _Stripes(this.stripes, {required this.height});

  static const top = SpaceTokens.space8;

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
