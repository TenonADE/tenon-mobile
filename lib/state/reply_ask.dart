import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'reply_data.dart';
import 'timeline.dart';

final _wide = RegExp(r'[\u3000-\u9fff\uff00-\uffef]');
final _wideEnd = RegExp(r'[？！：。…]$');
final _narrowEnd = RegExp(r'[?!:]$');

String _join(String label, String value) {
  final mark = _wideEnd.hasMatch(label)
      ? ''
      : _narrowEnd.hasMatch(label)
      ? ' '
      : _wide.hasMatch(label)
      ? '：'
      : ': ';
  return '$label$mark$value';
}

/// 回复里能操作的卡片：选择和小表单。回答是一条普通的用户消息，卡片的状态只从消息记录推导，规则和桌面端一致。
class ReplyAsk {
  ReplyAsk(this.line, this.name, this.data);

  /// 开始围栏在回复里的行号，从 0 算起。
  final int line;

  /// 卡片上的标题。同一条回复里标题相同的加上序号，回答才对得上。
  final String name;
  final ReplyData data;

  static final _any = RegExp(r'ui[ \t]+(?:choice|form)');
  static final _fence = RegExp(r'^[ \t]*(?:(?:[-*+]|\d{1,9}[.)])[ \t]+)*(`{3,}|~{3,})(.*)$');
  static final _info = RegExp(r'^[ \t]*ui[ \t]+(choice|form)[ \t]*$');

  /// 引用里的卡片只供查看，不算在内。
  static List<ReplyAsk> find(String text) {
    if (!_any.hasMatch(text)) return const [];
    final asks = <ReplyAsk>[];
    ({int line, String marker, String info, List<String> body})? open;
    void close() {
      final kind = _info.firstMatch(open!.info)?[1];
      if (kind != null) {
        if (parseReply(ReplyKind.values.byName(kind), open!.body.join('\n')) case final ReplyData data) {
          var name = data.title;
          for (var n = 2; asks.any((ask) => ask.name == name); n++) {
            name = data.title + (_wide.hasMatch(data.title) ? '（$n）' : ' ($n)');
          }
          asks.add(ReplyAsk(open!.line, name, data));
        }
      }
      open = null;
    }

    for (final (at, line) in text.split(RegExp(r'\r?\n')).indexed) {
      final match = _fence.firstMatch(line);
      final marker = match?[1];
      final info = match?[2] ?? '';
      if (open == null) {
        if (marker != null && !(marker[0] == '`' && info.contains('`'))) {
          open = (line: at, marker: marker, info: info, body: []);
        }
      } else if (marker != null && marker.startsWith(open!.marker) && info.trim().isEmpty) {
        close();
      } else {
        open!.body.add(line);
      }
    }
    if (open != null) close();
    return asks;
  }

  static final _known = Expando<List<ReplyAsk>>();

  /// 条目内容不变时只找一次。
  static List<ReplyAsk> of(AgentMessageItem item) => _known[item] ??= find(item.text);

  /// 一项文字最多写这么长，和桌面端一致。
  static const maxText = 2000;

  /// 还没动过时各项的值：选择没有默认，表单用给出的默认值。
  List<String> get initial =>
      data.kind == ReplyKind.choice ? const [''] : [for (final field in data.fields) field.value];

  bool ready(List<String> values) =>
      values.any((value) => value.trim().isNotEmpty) &&
      data.fields.indexed.every((field) => !field.$2.required || values[field.$1].trim().isNotEmpty);

  /// 发出的消息，只有卡片上看得到的问题和回答。没填的项不写。
  String message(List<String> values) => data.kind == ReplyKind.choice
      ? _join(name, values.first)
      : [
          name,
          for (final (at, field) in data.fields.indexed)
            if (values[at].trim() case final value when value.isNotEmpty) _join(field.label, value),
        ].join('\n');

  /// 消息是这张卡的回答时，取回各项的值。
  List<String>? read(String message) {
    final text = message.trim();
    if (data.kind == ReplyKind.choice) {
      for (final row in data.rows) {
        if (_join(name, row.first) == text) return [row.first];
      }
      return null;
    }
    final [title, ...lines] = text.split('\n');
    if (title != name || lines.isEmpty) return null;
    final values = [
      for (final field in data.fields)
        if (lines.firstOrNull case final line?
            when line.startsWith(_join(field.label, '')) && line.length > _join(field.label, '').length)
          if (line.substring(_join(field.label, '').length) case final value
              when field.options.isEmpty || field.options.contains(value))
            _take(lines, value)
          else
            ''
        else
          '',
    ];
    return lines.isEmpty ? values : null;
  }

  static String _take(List<String> lines, String value) {
    lines.removeAt(0);
    return value;
  }

  /// 收成一行时显示的问题和回答。
  String summary(List<String> values, String separator) =>
      _join(name, values.where((value) => value.isNotEmpty).join(separator));

  /// 这条消息回答了同一条回复里的哪张卡，都不是时为 -1。
  static int answered(List<ReplyAsk> asks, String message) => asks.indexWhere((ask) => ask.read(message) != null);

  /// [items] 是 [reply] 之后的条目，[index] 是第几张卡。返回回答，[skipped] 表示跳过了，都没有时还能答。
  ///
  /// 回答了同一条回复里的别的卡，这张仍可以答；用户说了别的话就算跳过。之后的回复又问了同一个问题时，再往后的回答算新卡的。
  static ({List<String>? values, bool skipped}) state(
    AgentMessageItem reply,
    int index,
    Iterable<SessionItem> items,
    bool Function(UserMessageItem item) incoming,
  ) {
    final asks = of(reply);
    final ask = asks[index];
    var skipped = false;
    for (final item in items) {
      if (item is AgentMessageItem && of(item).any((other) => other.name == ask.name)) {
        return (values: null, skipped: true);
      }
      if (item is! UserMessageItem || item.parentItemId != null || incoming(item)) continue;
      final text = spokenText(item);
      final at = answered(asks, text);
      if (at == index) return (values: ask.read(text), skipped: false);
      if (at < 0) skipped = true;
    }
    return (values: null, skipped: skipped);
  }
}

/// 卡片上没发送的选择和填写，放在会话状态里，滚出画面或离开页面都不丢。
class AskDraft extends ValueNotifier<List<String>> {
  AskDraft(super.value);

  void put(int index, String text) => value = [...value]..[index] = text;
}
