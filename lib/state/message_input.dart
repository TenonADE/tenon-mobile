import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';

const maxResourceReferences = 20;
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

/// 工作台卡片和正文里的 @ 共用引用。卡片独立于文字，只有从待办打开才标记开始。
class SessionMention {
  const SessionMention(this.id, this.title, {this.peerId})
    : kind = null,
      deviceId = null,
      deviceName = null,
      pinned = false;
  const SessionMention.resource(this.kind, this.id, this.title, {this.deviceId, this.deviceName, this.pinned = false})
    : peerId = null;
  const SessionMention.artifact(String id, String title) : this.resource('artifact', id, title);

  final String? kind;
  final String? deviceId;
  final String? deviceName;
  bool remoteFrom(String? target) => deviceId != null && deviceId != target;
  final bool pinned;
  bool get artifact => kind == 'artifact';
  bool get startsTodo => pinned && kind == 'todo';
  bool matches(SessionMention other) =>
      id == other.id && peerId == other.peerId && kind == other.kind && deviceId == other.deviceId;

  final String id;
  final String title;
  final String? peerId;

  Map<String, Object> toJson() => {
    'id': id,
    'title': title,
    'peerId': ?peerId,
    'kind': ?kind,
    'deviceId': ?deviceId,
    'deviceName': ?deviceName,
    if (pinned) 'pinned': true,
  };
}

List<SessionMention> readMentions(Map<String, dynamic> json) => [
  for (final ref in json['mentions'] ?? const [])
    if (ref['kind'] case final String kind)
      SessionMention.resource(
        kind,
        ref['id'],
        ref['title'],
        deviceId: ref['deviceId'],
        deviceName: ref['deviceName'],
        pinned: ref['pinned'] == true,
      )
    else
      SessionMention(ref['id'], ref['title'], peerId: ref['peerId']),
];

bool supportsMentions(
  DaemonClient client,
  List<PartnerRef> partners,
  List<SessionMention> mentions, [
  String? deviceId,
]) =>
    (partners.isEmpty || client.supports((f) => f.partners)) &&
    mentions.where((m) => m.kind != null).length <= maxResourceReferences &&
    mentions.every(
      (m) => switch (m.kind) {
        final kind? => m.remoteFrom(deviceId) ? client.resourceAccess : client.supportsResource(kind),
        null =>
          m.peerId == null ? client.supports((f) => f.sessionCollaboration) : client.supports((f) => f.remoteProjects),
      },
    );

typedef Draft = ({String text, List<PartnerRef> partners, List<SessionMention> mentions});

/// 首条话题消息与普通发送共用引用拆分，工作台资源不送进会话授权列表。
TopicMessage composeMessage(
  Draft draft,
  List<String> attachments, {
  Map<SessionMention, ResourceSource> sources = const {},
}) {
  final local = [
    for (final m in draft.mentions)
      if (m.kind == null && m.peerId == null) m.id,
  ];
  final remote = [
    for (final m in draft.mentions)
      if (m.peerId case final peer?) RemoteSessionReferencesItem(peerId: peer, sessionId: m.id, title: m.title),
  ];
  final resources = [
    for (final m in draft.mentions)
      if (m.kind case final kind?)
        ResourceReference(
          pluginId: 'workbench',
          kind: kind,
          id: m.id,
          title: m.title,
          source: sources[m],
          start: m.startsTodo ? true : null,
        ),
  ];
  return TopicMessage(
    text: draft.text,
    attachments: attachments.isEmpty ? null : attachments,
    partners: draft.partners.isEmpty ? null : draft.partners,
    references: local.isEmpty ? null : local,
    remoteReferences: remote.isEmpty ? null : remote,
    resourceReferences: resources.isEmpty ? null : resources,
  );
}

/// 正文里的 `@名字` 删掉后跟着去掉。
class MessageInput extends TextEditingController {
  MessageInput({super.text, this.partners = const [], this.mentions = const []});

  List<SessionMention> mentions;
  Draft get draft => (text: text, partners: partners, mentions: mentions);
  bool supported(DaemonClient client, String? deviceId) => supportsMentions(client, partners, mentions, deviceId);
  SessionMention? get card => mentions.where((m) => m.pinned).firstOrNull;
  Iterable<SessionMention> get inline => mentions.where((m) => !m.pinned);
  bool canSubmit(bool hasFiles) => text.trim().isNotEmpty || card?.startsTodo == true || card == null && hasFiles;
  bool get hasArtifacts => mentions.any((m) => m.artifact);
  bool get hasResources => mentions.any((m) => m.kind != null);

  void pin(SessionMention ref) {
    mentions = [ref, ...inline.where((m) => !ref.matches(m))];
    notifyListeners();
  }

  @override
  void clear() {
    final hadMentions = hasMentions;
    mentions = const [];
    partners = const [];
    final before = value;
    super.clear();
    if (hadMentions && before == value) notifyListeners();
  }

  // 空文字的首句也要触发草稿保存。
  void setDraft(Draft first) {
    mentions = first.mentions;
    partners = first.partners;
    final before = value;
    text = first.text;
    if (before == value) notifyListeners();
  }

  bool get hasMentions => partners.isNotEmpty || mentions.isNotEmpty;
  Iterable<String> get names => [...partners.map((p) => p.name), ...inline.map((m) => m.title)];

  Iterable<Match> _marks(String text, String title) => _mentionsIn(text, names).where((m) => m[1] == title);

  /// 在 [start] 处选中对话，要在写入 `@标题` 之前调用。同名的按在正文里的先后排。
  void mention(SessionMention ref, int start) {
    if (mentions.any(ref.matches)) return;
    final same = inline.where((m) => m.title == ref.title).toList();
    final before = _marks(text.substring(0, start), ref.title).length;
    mentions = [...mentions]..insert(before < same.length ? mentions.indexOf(same[before]) : mentions.length, ref);
  }

  void forget(SessionMention ref) {
    if (ref.pinned) {
      mentions = inline.toList();
      notifyListeners();
      return;
    }
    final same = inline.where((m) => m.title == ref.title).toList();
    final match = _marks(text, ref.title).elementAtOrNull(same.indexOf(ref));
    mentions = mentions.where((m) => m != ref).toList();
    if (match != null) text = text.replaceRange(match.start, match.end, '');
  }

  /// 正文里还留着的对话。同名的只去掉被改到的那一个。
  List<SessionMention> _kept(TextEditingValue next) {
    final after = next.text;
    // 光标后面没有改过。相同的字删掉一份时，只比较前后文字分不出是哪一份。
    var tail = next.selection.isValid ? after.length - next.selection.end : 0;
    if (!text.endsWith(after.substring(after.length - tail))) tail = 0;
    final shorter = min(text.length, after.length);
    while (tail < shorter &&
        !next.selection.isValid &&
        text[text.length - tail - 1] == after[after.length - tail - 1]) {
      tail++;
    }
    var head = 0;
    while (head < shorter - tail && text[head] == after[head]) {
      head++;
    }
    final gone = <SessionMention>{};
    for (final title in {for (final m in inline) m.title}) {
      final same = inline.where((m) => m.title == title).toList();
      final extra = same.length - _marks(after, title).length;
      if (extra <= 0) continue;
      final marks = _marks(text, title).toList();
      bool touched(int i) => i < marks.length && marks[i].end > head && marks[i].start < text.length - tail;
      gone.addAll(
        [
          for (final (i, ref) in same.indexed)
            if (touched(i)) ref,
          for (final (i, ref) in same.indexed.toList().reversed)
            if (!touched(i)) ref,
        ].take(extra),
      );
    }
    return gone.isEmpty ? mentions : mentions.where((m) => !gone.contains(m)).toList();
  }

  /// 正文里 @ 的搭档。要在改正文之前设好。
  List<PartnerRef> partners;

  /// `@名字` 的样式，由显示它的输入框设定。
  TextStyle? mentionStyle;

  @override
  set value(TextEditingValue next) {
    if (hasMentions && next.text != text) {
      final kept = {for (final match in _mentionsIn(next.text, names)) match[1]};
      mentions = _kept(next);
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
    List<TextSpan> mark(String text) => markMentions(text, partners, mentionStyle, inline.toList());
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
