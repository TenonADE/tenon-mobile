import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:tenon_mobile/state/reply_ask.dart';
import 'package:tenon_mobile/state/reply_data.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'items.dart';

/// reply_cases.json 和桌面端的 src/renderer/lib/reply-cases.json 是同一份，改一边要同步另一边。
void main() {
  final cases = jsonDecode(File('test/reply_cases.json').readAsStringSync()) as Map<String, dynamic>;

  for (final item in (cases['cards'] as List).cast<Map<String, dynamic>>()) {
    test(item['name'], () {
      final String text = item['text'];
      final writing = item['writing'] == true;
      final document = md.Document(
        blockSyntaxes: [ReplySyntax(writing: writing, partial: !text.endsWith('\n'))],
        extensionSet: md.ExtensionSet.gitHubFlavored,
        encodeHtml: false,
      );
      final node = document.parse(text).single as md.Element;
      List<String> cells(md.Node row) => [for (final cell in (row as md.Element).children!) cell.textContent];
      final shown = switch (node) {
        ReplyPending() => {'show': 'none'},
        ReplyData() => {
          'show': node.writing ? 'blank' : 'card',
          'kind': node.kind.name,
          'title': node.title,
          'recommended': node.recommended,
          'rows': node.rows,
          'fields': [
            for (final (:label, :options, :value, :hint, :required) in node.fields)
              {'label': label, 'options': options, 'value': value, 'hint': hint, 'required': required},
          ],
        },
        md.Element(tag: 'section') => {
          'show': 'table',
          'notes': [
            for (final note in node.children!)
              if ((note as md.Element).tag == 'p') note.textContent,
          ],
          'header': cells(((node.children!.last as md.Element).children!.first as md.Element).children!.single),
          'rows': [
            for (final row in ((node.children!.last as md.Element).children!.last as md.Element).children!) cells(row),
          ],
        },
        _ => {'show': 'code'},
      };
      // 表格里的单元格照常解析行内格式，这里只比较文字。
      Object? plain(Object? value) => jsonDecode(jsonEncode(value).replaceAll('**', ''));
      for (final MapEntry(:key, :value) in (item['expect'] as Map).entries) {
        expect(plain(shown[key]), plain(value), reason: key);
      }
    });
  }

  for (final item in (cases['messages'] as List).cast<Map<String, dynamic>>()) {
    test('消息只有看得到的问题和回答：${item['message']}', () {
      final ask = ReplyAsk.find(item['text'])[item['card']];
      final values = (item['values'] as List).cast<String>();
      expect(ask.message(values), item['message']);
      expect(ask.read(item['message']), item['read'] ?? values);
    });
  }

  for (final item in (cases['states'] as List).cast<Map<String, dynamic>>()) {
    test(item['name'], () {
      final items = <SessionItem>[
        for (final (at, entry) in (item['items'] as List).cast<Map<String, dynamic>>().indexed)
          entry['agent'] != null ? agent('$at', entry['agent']) : user('$at', entry['user'] ?? entry['incoming']),
      ];
      final incoming = {
        for (final (at, entry) in (item['items'] as List).cast<Map<String, dynamic>>().indexed)
          if (entry['incoming'] != null) '$at',
      };
      expect([
        for (final (index, _) in (item['expect'] as List).indexed)
          switch (ReplyAsk.state(
            items.first as AgentMessageItem,
            index,
            items.skip(1),
            (message) => incoming.contains(message.id),
          )) {
            (values: _?, skipped: _) => 'answered',
            (values: _, skipped: true) => 'skipped',
            _ => 'open',
          },
      ], item['expect']);
    });
  }

  test('必填项没填、什么都没选时不能发送', () {
    final [choice, form] = [for (final item in (cases['cards'] as List).take(2)) ReplyAsk.find(item['text']).single];
    expect(choice.ready(choice.initial), isFalse);
    expect(choice.ready(['先改手机产物页']), isTrue);
    expect(form.ready(form.initial), isTrue);
    expect(form.ready([' ', '测试版', '改了产物页']), isFalse);
    expect(ReplyAsk.find((cases['messages'] as List).last['text']).single.ready(['', '']), isFalse);
  });
}
