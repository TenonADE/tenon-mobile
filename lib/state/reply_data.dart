import 'dart:math';

import 'package:markdown/markdown.dart' as md;

/// 每种卡片的行数上限和列数范围，和桌面端一致。
enum ReplyKind {
  stats(12, 2, 3),
  chart(60, 2, 6),
  usage(20, 3, 3),
  compare(30, 3, 6),
  choice(6, 1, 2),
  form(4, 1, 4);

  const ReplyKind(this.limit, this.minColumns, this.maxColumns);
  final int limit;
  final int minColumns;
  final int maxColumns;

  bool get asks => this == choice || this == form;
  bool get numeric => this == chart || this == usage;
}

/// 表单的一项。有 [options] 时单选，没有时填文字。
typedef ReplyField = ({String label, List<String> options, String value, String hint, bool required});

/// 从围栏里认出的内容：卡片或普通表格。
sealed class ReplyContent {}

/// 认不出卡片但取得出表格，按普通表格显示。[notes] 是表格前面的标题、单位和其他文字。
class ReplyTable implements ReplyContent {
  const ReplyTable(this.notes, this.header, this.rows);

  final List<String> notes;
  final List<String> header;
  final List<List<String>> rows;

  md.Node get node => md.Element('section', [
    for (final note in notes) md.Element('p', [md.UnparsedContent(note)]),
    md.Element('table', [
      md.Element('thead', [_row('th', header)]),
      md.Element('tbody', [for (final row in rows) _row('td', row)]),
    ]),
  ]);

  static md.Element _row(String tag, List<String> cells) => md.Element('tr', [
    for (final cell in cells) md.Element(tag, [if (cell.isNotEmpty) md.UnparsedContent(cell)]),
  ]);
}

/// 保留原单元格，数字只用于绘图和计算，提示和复制不丢单位、精度和格式。
class ReplyData extends md.Element implements ReplyContent {
  ReplyData(
    this.kind,
    this.source,
    this.settings,
    this.header,
    this.rows,
    this.values, {
    this.fields = const [],
    this.writing = false,
  }) : super.withTag('pre');

  final ReplyKind kind;
  final String source;
  final Map<String, String> settings;
  final List<String> header;
  final List<List<String>> rows;
  final List<List<double?>> values;
  final List<ReplyField> fields;

  /// 还在生成，只有已经写完整的标题和行。
  final bool writing;

  late final title = kind.asks ? _plain(settings['title'] ?? '') : settings['title'] ?? '';

  /// 在原文里分两次找到的是不是同一张。
  bool same(ReplyData other) => kind == other.kind && title == other.title && '$rows' == '${other.rows}';

  bool get line => settings['type'] == 'line';
  String get unit => settings['unit'] ?? '';

  /// 方案对比的列，或选择卡的行。
  late final recommended = kind == ReplyKind.choice
      ? rows.indexWhere((row) => row.first == _plain(settings['recommend'] ?? ''))
      : header.indexWhere((s) => s == settings['recommend'], min(1, header.length));
}

/// 种类还没写完，先不显示。
class ReplyPending extends md.Element {
  ReplyPending() : super.withTag('pre');
}

/// 在 Markdown 自己识别的围栏上认卡片，认不出时退成表格，连表格都取不出时保留原来的 pre 节点。
///
/// [writing] 表示这一段后面还有内容，没闭合的先显示骨架。[partial] 表示最后一行没写完。
class ReplySyntax extends md.FencedCodeBlockSyntax {
  const ReplySyntax({this.summary, this.writing = false, this.partial = false});

  final String Function(ReplyKind)? summary;
  final bool writing;
  final bool partial;
  static final _opening = RegExp(
    '^ {0,3}(`{3,}|~{3,})[ \\t]*ui[ \\t]+(${ReplyKind.values.map((kind) => kind.name).join('|')})\\s*\$',
  );
  static final _started = RegExp(r'^ {0,3}(`{3,}|~{3,})[ \t]*ui(?:[ \t]+[a-z]*)?$');
  static final _title = RegExp(r'^title\s*:\s*(.+)$');

  static String? firstTitle(String text, String Function(ReplyKind) label) {
    if (!text.contains('ui')) return null;
    final lines = text.trimLeft().split('\n');
    final match = _opening.firstMatch(lines.first);
    if (match == null) return null;
    for (final line in lines.skip(1)) {
      if (line.trim().isEmpty || !line.contains(':')) break;
      final title = _title.firstMatch(line.trim())?[1]?.trim();
      if (title != null && title.isNotEmpty) return title;
    }
    return label(ReplyKind.values.byName(match[2]!));
  }

  @override
  md.Node parse(md.BlockParser parser) {
    final first = parser.current;
    final opening = first.content;
    final pre = super.parse(parser);
    final match = _opening.firstMatch(opening);
    final lines = parser.lines;
    final start = lines.indexOf(first);
    if (match == null) {
      return writing && partial && start == lines.length - 1 && _started.hasMatch(opening) ? ReplyPending() : pre;
    }
    if (summary case final label?) {
      return md.Element.text('p', firstTitle('$opening\n${pre.textContent}', label)!);
    }
    final marker = match[1]!;
    final stop = parser.isDone ? lines.length : lines.indexOf(parser.current, start + 1);
    final end = lines[stop - 1].content.trim();
    final closed = stop - 1 > start && end.startsWith(marker) && end == marker[0] * end.length;
    final kind = ReplyKind.values.byName(match[2]!);
    // 代码正文总是以换行结尾。
    final body = pre.textContent.isEmpty ? '' : pre.textContent.substring(0, pre.textContent.length - 1);
    if (writing && !closed) {
      return parseReply(kind, partial ? body.substring(0, max(0, body.lastIndexOf('\n'))) : body, writing: true)!
          as ReplyData;
    }
    final source = lines.getRange(start, stop).map((line) => line.content).join('\n');
    return switch (parseReply(kind, body, source: source)) {
      null => pre,
      final ReplyData data => data,
      final ReplyTable table => table.node,
    };
  }
}

final _divider = RegExp(r'^:?-+:?$');
final _dividerLine = RegExp(r'^[\s|:-]*-[\s|:-]*$');
final _setting = RegExp(r'^([^:|]+):\s*(.*)$');
final _rule = RegExp(r'^-+$');

List<String> _cells(String line) {
  final cells = line.split(RegExp(r'(?<!\\)\|'));
  if (cells.first.isEmpty) cells.removeAt(0);
  if (cells.isNotEmpty && cells.last.isEmpty) cells.removeLast();
  return [for (final cell in cells) cell.trim().replaceAll(r'\|', '|')];
}

final _number = RegExp(r'^([+-]?(?:(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?|\.\d+))\s*(?:%|[\p{L}°µ/]+)?$', unicode: true);

double? _value(String cell) {
  final number = _number.firstMatch(cell)?[1];
  if (number == null) return null;
  final value = double.tryParse(number.replaceAll(',', ''));
  return value != null && value.isFinite ? value : null;
}

/// 有不合法的数值时返回 null。
List<double?>? _numbers(ReplyKind kind, List<String> row) {
  final numbers = <double?>[];
  for (final cell in row.skip(1)) {
    final value = _value(cell);
    if (value == null && (kind == ReplyKind.usage || cell.isNotEmpty)) return null;
    numbers.add(value);
  }
  return kind == ReplyKind.usage && numbers[1]! <= 0 ? null : numbers;
}

final _mark = RegExp(r'(\*\*|`)(.+?)\1');

/// 选项和字段名会原样写进消息，去掉加粗和代码标记。
String _plain(String text) => text.replaceAllMapped(_mark, (match) => match[2]!).trim();

bool _unique(Iterable<String> names) => names.every((name) => name.isNotEmpty) && names.toSet().length == names.length;

final _required = RegExp(r'^(.*[^*\s])\s*\*$');

ReplyField _field(List<String> row) {
  String cell(int index) => row.elementAtOrNull(index) ?? '';
  final name = _required.firstMatch(row.first)?[1];
  final choices = cell(1);
  final options = [
    if (choices.isNotEmpty)
      for (final option in choices.split(choices.contains(' / ') ? ' / ' : '/')) _plain(option),
  ];
  final preset = _plain(cell(2));
  return (
    label: _plain(name ?? row.first),
    options: options,
    value: options.isNotEmpty && !options.contains(preset) ? '' : preset,
    hint: _plain(cell(3)),
    required: name != null,
  );
}

/// 从围栏里的正文认出卡片或表格。[writing] 时 [body] 只含写完的行，缺的部分先空着。
ReplyContent? parseReply(ReplyKind kind, String body, {String source = '', bool writing = false}) {
  final lines = [for (final line in body.split('\n')) line.trim()];
  final divider = lines.indexed
      .where(
        (row) =>
            row.$1 > 0 &&
            lines[row.$1 - 1].isNotEmpty &&
            row.$2.contains('|') &&
            _dividerLine.hasMatch(row.$2) &&
            _cells(row.$2).every(_divider.hasMatch),
      )
      .firstOrNull
      ?.$1;
  final settings = <String, String>{};
  final notes = <String>[];
  for (final line in divider == null ? lines : lines.take(divider - 1)) {
    if (_setting.firstMatch(line) case final setting?) {
      settings[setting[1]!.trim()] = setting[2]!;
    } else if (line.isNotEmpty && !_rule.hasMatch(line)) {
      notes.add(line);
    }
  }
  final header = divider == null ? <String>[] : _cells(lines[divider - 1]);
  final rows = [
    if (divider != null)
      for (final line in lines.skip(divider + 1))
        if (line.isNotEmpty) _cells(line),
  ];
  final sized = header.length >= kind.minColumns && header.length <= kind.maxColumns;
  bool valid(List<String> row) =>
      sized && row.length == header.length && (!kind.numeric || _numbers(kind, row) != null);
  ReplyData card(List<List<String>> shown) => ReplyData(
    kind,
    source,
    settings,
    header,
    kind == ReplyKind.choice
        ? [
            for (final row in shown) [for (final cell in row) _plain(cell)],
          ]
        : shown,
    [
      if (kind.numeric)
        for (final row in shown) _numbers(kind, row)!,
    ],
    fields: [
      if (kind == ReplyKind.form)
        for (final row in shown) _field(row),
    ],
    writing: writing,
  );
  if (writing) return card(rows.where(valid).take(kind.limit).toList());
  if (rows.isEmpty) return null;

  if (notes.isEmpty &&
      rows.length <= kind.limit &&
      _cells(lines[divider!]).length == header.length &&
      rows.every(valid) &&
      (kind != ReplyKind.chart || const {null, '', 'bar', 'line'}.contains(settings['type']))) {
    final data = card(rows);
    // 斜杠开头的消息会被当成命令。
    if (!kind.asks || data.title.isNotEmpty && !data.title.startsWith('/') && _askable(data)) return data;
  }
  final width = [header, ...rows].map((row) => row.length).reduce(max);
  List<String> fill(List<String> row) => [for (var i = 0; i < width; i++) row.elementAtOrNull(i) ?? ''];
  final title = kind.asks ? _plain(settings['title'] ?? '') : settings['title'] ?? '';
  final caption = [title, settings['unit'] ?? ''].where((s) => s.isNotEmpty).join(' · ');
  return ReplyTable([if (caption.isNotEmpty) caption, ...notes], fill(header), [for (final row in rows) fill(row)]);
}

bool _askable(ReplyData data) => data.kind == ReplyKind.choice
    ? data.rows.length > 1 && _unique(data.rows.map((row) => row.first))
    : _unique(data.fields.map((field) => field.label)) &&
          data.fields.every((field) => field.options.isEmpty || field.options.length > 1 && _unique(field.options));
