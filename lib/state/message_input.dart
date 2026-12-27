import 'package:flutter/widgets.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

/// 没发出的一段话和其中 @ 的搭档。
typedef Draft = ({String text, List<PartnerRef> partners});

/// 写消息的输入框。从列表里选中的搭档记在 [partners]，正文里的 `@名字` 删掉后跟着去掉。
class MessageInput extends TextEditingController {
  MessageInput({super.text, this.partners = const []});

  /// 正文里 @ 的搭档。要在改正文之前设好。
  List<PartnerRef> partners;

  /// `@名字` 的样式，由显示它的输入框设定。
  TextStyle? mentionStyle;

  @override
  set value(TextEditingValue next) {
    final names = {for (final match in _mentionsIn(next.text, partners)) match[1]};
    if (partners.any((partner) => !names.contains(partner.name))) {
      partners = [
        for (final partner in partners)
          if (names.contains(partner.name)) partner,
      ];
    }
    super.value = next;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final composing = withComposing && value.isComposingRangeValid ? value.composing : TextRange.empty;
    List<TextSpan> mark(String text) => markMentions(text, partners, mentionStyle);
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
Iterable<Match> _mentionsIn(String text, List<PartnerRef> partners) {
  if (partners.isEmpty) return const [];
  final names = [for (final PartnerRef(:name) in partners) name]..sort((a, b) => b.length - a.length);
  return RegExp('@(${names.map(RegExp.escape).join('|')})').allMatches(text);
}

/// 把 [text] 里 [partners] 的 `@名字` 换成 [style]。
List<TextSpan> markMentions(String text, List<PartnerRef> partners, TextStyle? style) {
  final spans = <TextSpan>[];
  var end = 0;
  for (final match in _mentionsIn(text, partners)) {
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
  if (RegExp(r'^\s|[\r\n。！？!?]|\.(\s|$)').hasMatch(query)) return null;
  // 已经选好的，后面接着写的是正文。
  if (_mentionsIn(text, input.partners).any((match) => match.start == start)) return null;
  return (start: start, query: query.trim().toLowerCase());
}
