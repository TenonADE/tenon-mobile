import 'package:markdown/markdown.dart' as md;

enum ReplyKind {
  stats(12, 2, 3),
  chart(60, 2, 6),
  usage(20, 3, 3),
  compare(30, 3, 6);

  const ReplyKind(this.limit, this.minColumns, this.maxColumns);
  final int limit;
  final int minColumns;
  final int maxColumns;
}

/// 保留原单元格，数字只用于绘图和计算，提示和复制不丢单位、精度和格式。
class ReplyData extends md.Element {
  ReplyData(this.kind, this.source, this.settings, this.header, this.rows, this.values) : super.withTag('pre');

  final ReplyKind kind;
  final String source;
  final Map<String, String> settings;
  final List<String> header;
  final List<List<String>> rows;
  final List<List<double?>> values;

  String get title => settings['title'] ?? '';
  bool get line => settings['type'] == 'line';
  int get recommended => header.indexWhere((s) => s == settings['recommend'], 1);
  String get unit => settings['unit'] ?? '';
}

/// 在 Markdown 自己识别的围栏上检查闭合。未完成、未知或解析失败时保留原来的 pre 节点。
class ReplySyntax extends md.FencedCodeBlockSyntax {
  const ReplySyntax({this.summary});

  final String Function(ReplyKind)? summary;
  static final _opening = RegExp(r'^ {0,3}(`{3,}|~{3,})[ \t]*ui[ \t]+(stats|chart|usage|compare)\s*$');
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
    if (match == null) return pre;
    if (summary case final label?) {
      return md.Element.text('p', firstTitle('$opening\n${pre.textContent}', label)!);
    }
    final marker = match[1]!;
    final lines = parser.lines;
    final start = lines.indexOf(first);
    final stop = parser.isDone ? lines.length : lines.indexOf(parser.current, start + 1);
    final end = lines[stop - 1].content.trim();
    if (!end.startsWith(marker) || end != marker[0] * end.length) return pre;
    final kind = ReplyKind.values.byName(match[2]!);
    final source = lines.getRange(start, stop).map((line) => line.content).join('\n');
    return _parse(kind, pre.textContent, source) ?? pre;
  }
}

final _divider = RegExp(r'^:?-+:?$');
final _setting = RegExp(r'^([^:|]+):\s*(.*)$');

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

ReplyData? _parse(ReplyKind kind, String body, String source) {
  final lines = body.trim().split('\n').map((s) => s.trim()).toList();
  final settings = <String, String>{};
  var start = 0;
  while (start < lines.length) {
    final setting = _setting.firstMatch(lines[start]);
    if (setting == null) break;
    settings[setting[1]!.trim()] = setting[2]!;
    start++;
  }
  if (start > 0) {
    if (start == lines.length || lines[start].isNotEmpty) return null;
    while (start < lines.length && lines[start].isEmpty) {
      start++;
    }
  }
  final count = lines.length - start - 2;
  if (count < 1 || count > kind.limit) return null;
  final header = _cells(lines[start]);
  final divider = _cells(lines[start + 1]);
  final columns = header.length;
  if (columns < kind.minColumns ||
      columns > kind.maxColumns ||
      divider.length != columns ||
      !divider.every(_divider.hasMatch)) {
    return null;
  }
  if (kind == ReplyKind.chart && !const {'bar', 'line'}.contains(settings['type'] ?? 'bar')) return null;
  final rows = <List<String>>[];
  final values = <List<double?>>[];
  for (final line in lines.skip(start + 2)) {
    final cells = _cells(line);
    if (cells.length != columns) return null;
    rows.add(cells);
    if (kind != ReplyKind.chart && kind != ReplyKind.usage) continue;
    final numbers = <double?>[];
    for (final cell in cells.skip(1)) {
      final value = _value(cell);
      if (value == null && (kind == ReplyKind.usage || cell.isNotEmpty)) return null;
      numbers.add(value);
    }
    if (kind == ReplyKind.usage && numbers.last! <= 0) return null;
    values.add(numbers);
  }
  return ReplyData(kind, source, settings, header, rows, values);
}
