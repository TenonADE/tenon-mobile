import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';

const maxTextBytes = 150 * 1024;

bool isLongText(String text) => text.length * 3 > maxTextBytes && utf8.encode(text).length > maxTextBytes;

/// 软键盘粘贴只报告编辑前后的值。一次替换超长内容时只转这一段，保留原选区。
String? pastedText(TextEditingValue before, TextEditingValue after) {
  if (!after.composing.isCollapsed || after.text.length * 3 <= maxTextBytes) return null;
  final range = before.selection.isValid ? before.selection : TextSelection.collapsed(offset: before.text.length);
  final end = after.text.length - (before.text.length - range.end);
  if ((end - range.start) * 3 <= maxTextBytes ||
      !after.text.startsWith(range.textBefore(before.text)) ||
      !after.text.endsWith(range.textAfter(before.text))) {
    return null;
  }
  final inserted = after.text.substring(range.start, end);
  return isLongText(inserted) ? inserted : null;
}

/// 输入时选定的对话。标题跟着草稿走，重命名后仍能按原来的 @ 找到。
class SessionMention {
  const SessionMention(this.id, this.title, {this.peerId});

  final String id;
  final String title;
  final String? peerId;

  Map<String, String> toJson() => {'id': id, 'title': title, 'peerId': ?peerId};
}

List<SessionMention> readMentions(Map<String, dynamic> json) => [
  for (final ref in json['mentions'] ?? const []) SessionMention(ref['id'], ref['title'], peerId: ref['peerId']),
];

bool supportsMentions(DaemonClient client, List<PartnerRef> partners, List<SessionMention> mentions) =>
    (partners.isEmpty || client.supports((f) => f.partners)) &&
    (mentions.every((m) => m.peerId != null) || client.supports((f) => f.sessionCollaboration)) &&
    (mentions.every((m) => m.peerId == null) || client.supports((f) => f.remoteProjects));

typedef Draft = ({String text, List<PartnerRef> partners, List<SessionMention> mentions});

/// 只记录从列表里选中的搭档和对话。正文里的 `@名字` 删掉后跟着去掉。
class MessageInput extends TextEditingController {
  MessageInput({super.text, this.partners = const [], this.mentions = const []});

  List<SessionMention> mentions;
  Draft get draft => (text: text, partners: partners, mentions: mentions);
  bool supported(DaemonClient client) => supportsMentions(client, partners, mentions);
  bool get hasMentions => partners.isNotEmpty || mentions.isNotEmpty;
  Iterable<String> get names => [...partners.map((p) => p.name), ...mentions.map((m) => m.title)];

  void forget(SessionMention ref) {
    final match = _mentionsIn(text, names).where((m) => m[1] == ref.title).firstOrNull;
    mentions = mentions.where((m) => m != ref).toList();
    if (match != null) text = text.replaceRange(match.start, match.end, '');
  }

  /// 正文里 @ 的搭档。要在改正文之前设好。
  List<PartnerRef> partners;

  /// `@名字` 的样式，由显示它的输入框设定。
  TextStyle? mentionStyle;

  @override
  set value(TextEditingValue next) {
    if (hasMentions && next.text != text) {
      final kept = {for (final match in _mentionsIn(next.text, names)) match[1]};
      if (mentions.any((m) => !kept.contains(m.title))) {
        mentions = mentions.where((m) => kept.contains(m.title)).toList();
      }
      if (partners.any((partner) => !kept.contains(partner.name))) {
        partners = [
          for (final partner in partners)
            if (kept.contains(partner.name)) partner,
        ];
      }
    }
    super.value = next;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final composing = withComposing && value.isComposingRangeValid ? value.composing : TextRange.empty;
    List<TextSpan> mark(String text) => markMentions(text, partners, mentionStyle, mentions);
    return TextSpan(
      style: style,
      children: composing.isCollapsed
          ? mark(text)
          : [
              ...mark(composing.textBefore(text)),
              // 输入法还没选定的字照常加下划线。
              TextSpan(
                text: composing.textInside(text),
                style: const TextStyle(decoration: TextDecoration.underline),
              ),
              ...mark(composing.textAfter(text)),
            ],
    );
  }
}

/// 名字的开头相同时取最长的。
Iterable<Match> _mentionsIn(String text, Iterable<String> titles) {
  if (titles.isEmpty) return const [];
  final names = titles.toList()..sort((a, b) => b.length - a.length);
  return RegExp('@(${names.map(RegExp.escape).join('|')})').allMatches(text);
}

/// 把 [text] 里 [partners] 的 `@名字` 换成 [style]。
List<TextSpan> markMentions(
  String text,
  List<PartnerRef> partners,
  TextStyle? style, [
  List<SessionMention> mentions = const [],
]) {
  final spans = <TextSpan>[];
  var end = 0;
  for (final match in _mentionsIn(text, [...partners.map((p) => p.name), ...mentions.map((m) => m.title)])) {
    spans
      ..add(TextSpan(text: text.substring(end, match.start)))
      ..add(TextSpan(text: match[0], style: style));
    end = match.end;
  }
  return spans..add(TextSpan(text: text.substring(end)));
}

/// 光标前正在写的 `@` 和后面的查找词。
({int start, String query})? mentionAt(MessageInput input) {
  final TextEditingValue(:text, :selection) = input.value;
  if (!selection.isValid || !selection.isCollapsed) return null;
  final before = selection.textBefore(text);
  final start = before.lastIndexOf('@');
  // 前面是字母或数字的多半是邮箱。
  if (start < 0 || (start > 0 && RegExp(r'[a-zA-Z0-9_.+-]').hasMatch(before[start - 1]))) return null;
  final query = before.substring(start + 1);
  // 紧跟空格或写完一句就是正文。名字里可以有空格。
  if (query.length > 120 || RegExp(r'^\s|[\r\n。！？!?]|\.(\s|$)').hasMatch(query)) return null;
  // 已经选好的，后面接着写的是正文。
  if (_mentionsIn(text, input.names).any((match) => match.start == start)) return null;
  return (start: start, query: query.trim());
}
