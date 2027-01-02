import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/reply_data.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'reply_ask.dart';
import 'reply_chart.dart';
import 'theme.dart';

extension ReplyLabels on Strings {
  String replyLabel(ReplyKind kind) => switch (kind) {
    ReplyKind.stats => replyStats,
    ReplyKind.chart => replyChart,
    ReplyKind.usage => replyUsage,
    ReplyKind.compare => replyCompare,
    ReplyKind.choice => replyChoice,
    ReplyKind.form => replyForm,
  };

  String? replyTitle(String text) => ReplySyntax.firstTitle(text, replyLabel);
}

class ReplyView extends StatelessWidget {
  ReplyView(this.data, MarkdownBuilderDelegate delegate, MarkdownStyleSheet style, {super.key})
    : body = switch (data.kind) {
        ReplyKind.choice || ReplyKind.form => data.writing ? AskBlank(data) : AskView(data),
        ReplyKind.chart => _Inset(ReplyChart(data, key: ValueKey(data.source))),
        _ when data.rows.isEmpty => const _Inset(ReplyBlank()),
        ReplyKind.stats => _Inset(_Stats(data)),
        ReplyKind.usage => _Inset(_Usage(data)),
        ReplyKind.compare => _Compare(data, _cells(data, delegate, style)),
      };

  final ReplyData data;
  final Widget body;

  @override
  Widget build(BuildContext context) => ReplyFrame(
    title: data.title.isEmpty && !data.writing ? Strings.of(context).replyLabel(data.kind) : data.title,
    source: data.writing ? null : data.source,
    child: body,
  );
}

/// 标题、复制原文的按钮和内容。[source] 为 null 表示还在生成，标题没写出来时先占位。
class ReplyFrame extends StatelessWidget {
  const ReplyFrame({super.key, required this.title, required this.source, required this.child});

  final String title;
  final String? source;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              const SizedBox(width: 12),
              Expanded(
                child: title.isEmpty
                    ? const ReplyBlank(widths: [.35])
                    : Text(title, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
              ),
              if (source case final source?)
                IconButton(
                  tooltip: Strings.of(context).replyCopySource,
                  onPressed: () => copyText(context, source),
                  icon: LineIcon(LineIcons.copy, color: colors.textSecondary, size: 18),
                )
              else
                const SizedBox(width: 12),
            ],
          ),
        ),
        child,
      ],
    );
  }
}

class _Inset extends StatelessWidget {
  const _Inset(this.child);
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), child: child);
}

/// 内容还没写出来时的占位条，[widths] 是各条占的宽度。
class ReplyBlank extends StatelessWidget {
  const ReplyBlank({super.key, this.widths = const [.6, .4]});
  final List<double> widths;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [
      for (final width in widths)
        FractionallySizedBox(
          widthFactor: width,
          child: Container(
            height: 12,
            decoration: BoxDecoration(color: context.colors.selected, borderRadius: TenonRadius.sm),
          ),
        ),
    ],
  );
}

class _Stats extends StatelessWidget {
  const _Stats(this.data);
  final ReplyData data;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sizes = context.sizes;
    final meta = sizes.meta(colors.textSecondary);
    final width = MediaQuery.textScalerOf(context).scale(meta.fontSize!) * 9;
    return LayoutBuilder(
      builder: (_, bounds) {
        final columns = ((bounds.maxWidth + 8) / (width + 8)).floor().clamp(1, data.rows.length);
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final row in data.rows)
              Container(
                width: (bounds.maxWidth + 8) / columns - 8,
                decoration: BoxDecoration(
                  color: colors.raised,
                  border: Border.all(color: colors.borderSubtle),
                  borderRadius: TenonRadius.sm,
                ),
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Text(row.first, style: meta),
                    Text(row[1], style: sizes.page(colors.textPrimary)),
                    if (row.length == 3 && row[2].isNotEmpty)
                      Text(
                        row[2].startsWith('+')
                            ? '↑ ${row[2]}'
                            : row[2].startsWith('-')
                            ? '↓ ${row[2]}'
                            : row[2],
                        style: meta,
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Usage extends StatelessWidget {
  const _Usage(this.data);
  final ReplyData data;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    final meta = sizes.meta(colors.textSecondary);
    final unit = data.unit.isEmpty ? '' : ' ${data.unit}';
    Widget usage(int i, List<String> row) {
      final used = data.values[i][0]!;
      final total = data.values[i][1]!;
      final ratio = used / total;
      final left = double.parse((total - used).toStringAsPrecision(12)).toString().replaceFirst(RegExp(r'\.0$'), '');
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 5,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text(row.first, style: sizes.ui(colors.textBody, weight: FontWeight.w600)),
              Text(
                '${(ratio * 100).toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}%',
                style: sizes.ui(colors.link, weight: FontWeight.w600),
              ),
            ],
          ),
          ClipRRect(
            borderRadius: TenonRadius.full,
            child: ColoredBox(
              color: colors.selected,
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: ratio.clamp(0, 1),
                child: Container(height: 7, color: colors.link),
              ),
            ),
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text('${row[1]} / ${row[2]}$unit', style: meta),
              Text(strings.quotaRemaining('$left$unit'), style: meta),
            ],
          ),
        ],
      );
    }

    return Column(spacing: 16, children: [for (final (i, row) in data.rows.indexed) usage(i, row)]);
  }
}

/// 链接沿用所在消息或笔记的打开规则，手势识别器也跟着 Markdown 段落一起释放。
List<List<TextSpan>> _cells(ReplyData data, MarkdownBuilderDelegate delegate, MarkdownStyleSheet style) {
  final document = md.Document(encodeHtml: false);
  TextSpan span(md.Node node, [GestureRecognizer? link]) {
    if (node is! md.Element) return TextSpan(text: node.textContent, recognizer: link);
    if (node.tag == 'a') link = delegate.createLink(node.textContent, node.attributes['href'], '');
    return TextSpan(
      style: switch (node.tag) {
        'strong' => style.strong,
        'code' => style.code,
        'a' => TextStyle(color: style.a?.color),
        _ => null,
      },
      children: [for (final child in node.children ?? <md.Node>[]) span(child, link)],
    );
  }

  return [
    for (final row in [data.header, ...data.rows])
      [for (final cell in row) TextSpan(children: document.parseInline(cell).map(span).toList())],
  ];
}

class _Compare extends StatefulWidget {
  const _Compare(this.data, this.cells);
  final ReplyData data;
  final List<List<TextSpan>> cells;

  @override
  State<_Compare> createState() => _CompareState();
}

class _CompareState extends State<_Compare> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sizes = context.sizes;
    final data = widget.data;
    final count = data.header.length - 1;
    final recommended = data.recommended;
    final edge = BorderSide(color: colors.borderSubtle);
    Widget cell(int row, int col) {
      final selected = col == recommended;
      final child = Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: col == 0
              ? colors.raised
              : selected
              ? colors.tint
              : null,
          border: Border(top: edge, right: col == count ? BorderSide.none : edge),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              widget.cells[row][col],
              style: sizes.meta(
                selected && row == 0 ? colors.link : colors.textBody,
                weight: row == 0 || col == 0 ? FontWeight.w600 : null,
              ),
            ),
            if (selected && row == 0) Text(Strings.of(context).batchRecommended, style: sizes.micro(colors.link)),
          ],
        ),
      );
      if (col != 0) return child;
      return ListenableBuilder(
        listenable: _scroll,
        child: child,
        builder: (_, child) => Transform.translate(offset: Offset(_scroll.offset, 0), child: child),
      );
    }

    return LayoutBuilder(
      builder: (_, bounds) {
        final first = min(88.0, bounds.maxWidth * .28);
        final width = max(104.0, (bounds.maxWidth - first) / count);
        return RawScrollbar(
          thumbColor: colors.textTertiary,
          thickness: 3,
          mainAxisMargin: 8,
          crossAxisMargin: 3,
          radius: TenonRadius.full.topLeft,
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(bottom: 10),
            child: Table(
              // 从右往左画，第一列最后画在滚动的列上方，行高仍由同一张表决定。
              textDirection: TextDirection.rtl,
              defaultVerticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
              defaultColumnWidth: FixedColumnWidth(width),
              columnWidths: {count: FixedColumnWidth(first)},
              children: [
                for (var r = 0; r < widget.cells.length; r++)
                  TableRow(children: [for (var c = count; c >= 0; c--) cell(r, c)]),
              ],
            ),
          ),
        );
      },
    );
  }
}
