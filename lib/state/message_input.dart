import 'dart:convert';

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
  const SessionMention(this.id, this.title, {this.peerId, this.start})
    : kind = null,
      deviceId = null,
      deviceName = null,
      pinned = false;
  const SessionMention.resource(
    this.kind,
    this.id,
    this.title, {
    this.deviceId,
    this.deviceName,
    this.pinned = false,
    this.start,
  }) : peerId = null;
  const SessionMention.artifact(String id, String title) : this.resource('artifact', id, title);

  final String? kind;
  final String? deviceId;
  final String? deviceName;
  bool remoteFrom(String? target) => deviceId != null && deviceId != target;
  final bool pinned;
  bool get artifact => kind == 'artifact';
  bool get startsTodo => pinned && kind == 'todo';
  bool same(SessionMention other) =>
      id == other.id && peerId == other.peerId && kind == other.kind && deviceId == other.deviceId;

  final String id;
  final String title;
  final String? peerId;

  /// 只在本机草稿和队列里保存位置。旧草稿按正文里的先后顺序定位，卡片没有位置。
  final int? start;

  SessionMention at(int offset) => switch (kind) {
    null => SessionMention(id, title, peerId: peerId, start: offset),
    final kind => SessionMention.resource(
      kind,
      id,
      title,
      deviceId: deviceId,
      deviceName: deviceName,
      pinned: pinned,
      start: offset,
    ),
  };
  SessionMention shifted(int delta) => start == null || delta == 0 ? this : at(start! + delta);

  bool matches(String text, int at) => at >= 0 && at < text.length && text.startsWith('@$title', at);

  Map<String, Object> toJson() => {
    'id': id,
    'title': title,
    'peerId': ?peerId,
    'kind': ?kind,
    'deviceId': ?deviceId,
    'deviceName': ?deviceName,
    if (pinned) 'pinned': true,
    'start': ?start,
  };
}

List<SessionMention> readMentions(Map<String, dynamic> json) => [
  for (final ref in json['mentions'] ?? const [])
    if (ref['kind'] != 'note')
      if (ref['kind'] case final String kind)
        SessionMention.resource(
          kind,
          ref['id'],
          ref['title'],
          deviceId: ref['deviceId'],
          deviceName: ref['deviceName'],
          pinned: ref['pinned'] == true,
          start: ref['start'],
        )
      else
        SessionMention(ref['id'], ref['title'], peerId: ref['peerId'], start: ref['start']),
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
        final kind? => client.supportsResource(kind) && (!m.remoteFrom(deviceId) || client.resourceAccess),
        null =>
          m.peerId == null ? client.supports((f) => f.sessionCollaboration) : client.supports((f) => f.remoteProjects),
      },
    );

typedef Draft = ({String text, List<PartnerRef> partners, List<SessionMention> mentions});

/// 正文里的 `@名字` 删掉后跟着去掉。
class MessageInput extends TextEditingController {
  MessageInput({super.text, this.partners = const [], List<SessionMention> mentions = const []})
    : mentions = _locate(text ?? '', mentions);

  List<SessionMention> mentions;
  Draft get draft => (text: text, partners: partners, mentions: mentions);
  Draft get trimmed {
    final offset = text.trimLeft().length - text.length;
    return (text: text.trim(), partners: partners, mentions: [for (final ref in mentions) ref.shifted(offset)]);
  }

  bool supported(DaemonClient client, String? deviceId) => supportsMentions(client, partners, mentions, deviceId);
  SessionMention? get card => mentions.where((m) => m.pinned).firstOrNull;
  Iterable<SessionMention> get inline => mentions.where((m) => !m.pinned);
  bool canSubmit(bool hasFiles) => text.trim().isNotEmpty || card?.startsTodo == true || card == null && hasFiles;
  bool get hasArtifacts => mentions.any((m) => m.artifact);
  bool get hasResources => mentions.any((m) => m.kind != null);

  void pin(SessionMention ref) {
    mentions = [ref, ...inline.where((m) => !ref.same(m))];
    notifyListeners();
  }

  /// 同一条已经作为卡片或 @ 引用。没写来源的存在这台电脑上，即 [deviceId]。
  bool cites(SessionMention ref, String deviceId) => mentions.any(
    (m) => m.kind == ref.kind && m.id == ref.id && (m.deviceId ?? deviceId) == (ref.deviceId ?? deviceId),
  );

  /// 接在草稿末尾，原有的文字和引用不变。
  void cite(SessionMention ref, String deviceId) {
    if (!cites(ref, deviceId)) {
      final before = text.isEmpty || text.trimRight() != text ? text : '$text ';
      final next = '$before@${ref.title} ';
      edit(
        TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        ),
        picked: ref.at(before.length),
      );
    }
    _focusWanted = true;
    notifyListeners();
  }

  bool _focusWanted = false;

  /// 输入框显示出来后取走一次。
  bool takeFocus() {
    final wanted = _focusWanted;
    _focusWanted = false;
    return wanted;
  }

  void unpin() {
    mentions = inline.toList();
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

  static List<SessionMention> _locate(String text, List<SessionMention> refs) {
    if (refs.isEmpty) return const [];
    final legacy = refs.where((m) => m.start == null && !m.pinned);
    final matches = legacy.isEmpty
        ? const <Match>[]
        : _mentionsIn(text, legacy.map((m) => m.title)).where((hit) => !refs.any((m) => m.start == hit.start)).toList();
    final result = <SessionMention>[];
    for (final ref in refs) {
      if (ref.pinned) {
        result.add(ref);
      } else if (ref.start case final at?) {
        if (ref.matches(text, at)) result.add(ref);
      } else {
        final found = matches.indexWhere((m) => m[1] == ref.title);
        if (found >= 0) result.add(ref.at(matches.removeAt(found).start));
      }
    }
    return result;
  }

  /// 转为文字附件后，正文只留引用。
  void keepMentions() {
    final buffer = StringBuffer();
    for (final p in partners) {
      buffer.write('@${p.name} ');
    }
    mentions = mentions.map((ref) {
      if (ref.pinned) return ref;
      final start = buffer.length;
      buffer.write('@${ref.title} ');
      return ref.at(start);
    }).toList();
    text = buffer.toString();
  }

  /// 光标后方的原文随长度差移动，改掉的引用不转给别处手打的同名文字。
  List<SessionMention> _kept(TextEditingValue next) {
    final delta = next.text.length - text.length;
    final caret = next.selection.end;
    final kept = <SessionMention>[];
    for (final ref in mentions) {
      if (ref.pinned) {
        kept.add(ref);
        continue;
      }
      var start = ref.start!;
      if (start >= caret - delta) {
        start += delta;
      } else if (start + ref.title.length + 1 > caret) {
        continue;
      }
      if (ref.matches(next.text, start)) kept.add(ref.at(start));
    }
    return kept;
  }

  /// 正文里 @ 的搭档。要在改正文之前设好。
  List<PartnerRef> partners;

  /// `@名字` 的样式，由显示它的输入框设定。
  TextStyle? mentionStyle;

  @override
  set value(TextEditingValue next) => edit(next);

  void edit(TextEditingValue next, {SessionMention? picked}) {
    if (mentions.isNotEmpty) {
      if (inline.any((ref) => ref.start == null) || !next.selection.isValid) {
        mentions = _locate(next.text, mentions);
      } else if (next.text != text) {
        mentions = _kept(next);
      }
    }
    if (picked != null) {
      mentions = [
        ?card,
        ...[...inline, picked]..sort((a, b) => a.start!.compareTo(b.start!)),
      ];
      if (next == value) notifyListeners();
    }
    if (partners.isNotEmpty && next.text != text) {
      final kept = {for (final match in _mentionsIn(next.text, names)) match[1]};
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
    List<TextSpan> mark(String text, [int offset = 0]) => markMentions(text, partners, mentionStyle, mentions, offset);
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
              ...mark(composing.textAfter(text), composing.end),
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

/// 只用选中时的标题定位，改名不影响历史消息。
List<SessionMention> sentMentions(String text, UserMessageItem item) {
  final refs = [
    for (final id in item.references ?? const <String>[]) SessionMention(id, item.referenceTitles?[id] ?? ''),
    for (final m in item.remoteReferences ?? const <RemoteSessionReferencesItem>[])
      SessionMention(m.sessionId, m.title ?? '', peerId: m.peerId),
    for (final r in item.resourceReferences ?? const <ResourceReference>[])
      if (r.pluginId == 'workbench' && const {'todo', 'artifact'}.contains(r.kind))
        SessionMention.resource(
          r.kind,
          r.id,
          r.title,
          deviceId: r.source?.deviceId,
          deviceName: r.source?.name,
          pinned: r.start == true || r.card == true,
        ),
  ];
  if (refs.isEmpty) return const [];
  final names = [
    for (final ref in refs)
      if (!ref.pinned && ref.title.isNotEmpty) ref.title,
    for (final p in item.partners ?? const <PartnerRef>[]) p.name,
  ];
  final positions = <String, int?>{};
  final email = RegExp(r'[a-zA-Z0-9_.+-]');
  final word = RegExp(r'[\p{L}\p{N}_]', unicode: true);
  for (final hit in _mentionsIn(text, names)) {
    if (hit.start > 0 && email.hasMatch(text[hit.start - 1]) || word.matchAsPrefix(text, hit.end) != null) continue;
    final title = hit[1]!;
    positions[title] = positions.containsKey(title) ? null : hit.start;
  }
  return [
    for (final ref in refs)
      if (positions[ref.title] case final start?
          when !ref.pinned && names.indexOf(ref.title) == names.lastIndexOf(ref.title))
        ref.at(start)
      else
        ref,
  ];
}

/// 对话只标选中的位置，搭档仍按名字匹配。[offset] 是输入法组合区之后的正文起点。
List<TextSpan> markMentions(
  String text,
  List<PartnerRef> partners,
  TextStyle? style, [
  List<SessionMention> mentions = const [],
  int offset = 0,
]) {
  final marks = <int, int>{
    for (final match in _mentionsIn(text, partners.map((p) => p.name))) match.start: match.end,
    for (final ref in mentions)
      if (ref.start case final start? when ref.matches(text, start - offset))
        start - offset: start - offset + ref.title.length + 1,
  };
  final spans = <TextSpan>[];
  var end = 0;
  for (final start in marks.keys.toList()..sort()) {
    if (start < end) continue;
    spans
      ..add(TextSpan(text: text.substring(end, start)))
      ..add(TextSpan(text: text.substring(start, marks[start]), style: style));
    end = marks[start]!;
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
  if (input.mentions.any((m) => m.start == start) || input.partners.any((p) => text.startsWith('@${p.name}', start))) {
    return null;
  }
  return (start: start, query: query.trim());
}
