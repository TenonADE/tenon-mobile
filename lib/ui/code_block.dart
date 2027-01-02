import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:opal/opal.dart';

import '../l10n/strings.dart';
import '../state/reply_data.dart';
import 'found_mark.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'reply_ask.dart';
import 'reply_view.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// Markdown 里的代码块。[id] 加上它是这一段里的第几个，用来记住有没有展开。
class CodeBlockBuilder extends MarkdownElementBuilder {
  CodeBlockBuilder({
    required this.id,
    required this.live,
    required this.delegate,
    required this.style,
    this.asks = const {},
  });

  final MarkdownBuilderDelegate delegate;
  final MarkdownStyleSheet style;

  final String? id;
  final bool live;

  /// 能操作的卡片，按节点对应。
  final Map<ReplyData, AskPlace> asks;
  var _count = 0;

  @override
  Widget visitElementAfterWithContext(_, md.Element element, _, _) {
    if (element is ReplyPending) return const SizedBox.shrink();
    if (element is ReplyData) {
      final ask = asks[element];
      return ask == null ? ReplyView(element, delegate, style) : ReplyAskCard(ask, source: element.source);
    }
    final code = element.children!.first as md.Element;
    final (:lang, :name) = codeInfo(
      code.attributes['class']?.substring('language-'.length) ?? '',
      element.attributes['data-metadata'] ?? '',
    );
    return CodeBlock(
      code.textContent.replaceFirst(RegExp(r'\n$'), ''),
      id: id == null ? null : '$id:${_count++}',
      lang: lang,
      name: name,
      live: live,
    );
  }
}

/// 信息串里写了文件名就用文件名，否则用语言名，写法和桌面端一致：```ts src/a.ts、```ts title="a.ts"、```ts:src/a.ts。
({String lang, String name}) codeInfo(String info, String meta) {
  final [lang, ...rest] = info.split(':');
  final inline = rest.join(':').replaceFirst(RegExp(r'^\d+:\d+:'), '');
  final titled = RegExp(r'''(?:title|file|filename)=(?:"([^"]+)"|'([^']+)'|(\S+))''').firstMatch(meta);
  final bare = meta.split(RegExp(r'\s+')).where(RegExp(r'^[\w@./-]*[\w-]+\.\w+$').hasMatch).firstOrNull;
  final name = titled?[1] ?? titled?[2] ?? titled?[3] ?? (inline.isEmpty ? bare : inline);
  return (lang: lang.toLowerCase(), name: name ?? lang);
}

/// 历史里的长代码先收起，[live] 是看着它输出的，不收起，只能由用户收起。消息流以外始终显示全部。
class CodeBlock extends StatefulWidget {
  const CodeBlock(this.code, {super.key, this.id, this.lang = '', this.name = '', this.live = false});

  final String code;
  final String? id;
  final String lang;
  final String name;
  final bool live;

  @override
  State<CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<CodeBlock> {
  /// 超过这么多行就先收起，只留开头几行，和桌面端一致。
  static const _long = 20;
  static const _preview = 7;

  @override
  Widget build(BuildContext context) {
    final CodeBlock(:code, :id, :lang, :name, :live) = widget;
    final strings = Strings.of(context);
    final colors = context.colors;
    final style = context.sizes.code(colors.textBody);
    final strut = StrutStyle.fromTextStyle(style, forceStrutHeight: true);
    final view = context.findAncestorStateOfType<TimelineViewState>();
    final lines = code.split('\n');
    final long = id != null && view != null && lines.length > _long;
    final hit = context.findAncestorWidgetOfExactType<FoundMark>()?.pattern.firstMatch(code);
    final open = !long || view.isOpen(id, initial: live || hit != null);
    void toggle() {
      view!.toggle(context, id!);
      setState(() {});
    }

    final shown = open ? lines : lines.sublist(0, _preview);
    final spans = highlight(shown, lang, Theme.of(context).brightness);
    final actions = SelectionContainer.disabled(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: MaterialLocalizations.of(context).copyButtonLabel,
            icon: LineIcon(LineIcons.copy, size: 18, color: colors.textSecondary),
            onPressed: () => copyText(context, code),
          ),
          if (long && open)
            IconButton(
              tooltip: strings.collapseCode,
              icon: LineIcon(LineIcons.caretUp, size: 18, color: colors.textSecondary),
              onPressed: toggle,
            ),
        ],
      ),
    );
    final body = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      primary: false,
      padding: EdgeInsets.fromLTRB(12, name.isEmpty ? 12 : 0, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          SelectionContainer.disabled(
            child: ExcludeSemantics(
              child: Text(
                // 按最大的行号留宽，至少两位。
                [for (var i = 1; i <= shown.length; i++) '$i'.padLeft('${lines.length}'.length.clamp(2, 9))].join('\n'),
                style: style.copyWith(color: colors.textTertiary),
                strutStyle: strut,
              ),
            ),
          ),
          Text.rich(
            TextSpan(style: style, children: hit == null ? spans : _mark(spans, hit, FoundMark.highlight(colors))),
            strutStyle: strut,
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 没有写语言时不留标题行，按钮在右边单独占一列，不盖住代码。
        if (name.isEmpty)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: body),
              actions,
            ],
          )
        else ...[
          Row(
            children: [
              const SizedBox(width: 12),
              Expanded(
                child: SelectionContainer.disabled(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.sizes.meta(colors.textSecondary),
                  ),
                ),
              ),
              actions,
            ],
          ),
          body,
        ],
        if (!open)
          Center(
            child: SelectionContainer.disabled(
              child: TextButton(onPressed: toggle, child: Text(strings.showMoreLines(lines.length - _preview))),
            ),
          ),
      ],
    );
  }
}

/// 命中可能跨语法分词。只切开首尾两个词，保留原来的语法颜色，底色跟着文字横向滚动。
List<TextSpan> _mark(List<TextSpan> spans, Match hit, Color color) {
  var offset = 0;
  final marked = <TextSpan>[];
  for (final span in spans) {
    final text = span.text!;
    final start = (hit.start - offset).clamp(0, text.length);
    final end = (hit.end - offset).clamp(0, text.length);
    offset += text.length;
    if (start == end) {
      marked.add(span);
      continue;
    }
    if (start > 0) marked.add(TextSpan(text: text.substring(0, start), style: span.style));
    marked.add(
      TextSpan(
        text: text.substring(start, end),
        style: (span.style ?? const TextStyle()).copyWith(backgroundColor: color),
      ),
    );
    if (end < text.length) marked.add(TextSpan(text: text.substring(end), style: span.style));
  }
  return marked;
}

final _languages = LanguageRegistry.of(
  const [],
  includeDefaults: true,
  fallbackLanguageNames: {
    for (final name in const ['tsx', 'mts', 'cts']) name: BuiltInLanguages.typescript.name,
    for (final name in const ['jsx', 'mjs', 'cjs']) name: BuiltInLanguages.js.name,
  },
);

/// 不认识的语言按纯文本显示。
List<TextSpan> highlight(List<String> lines, String lang, Brightness brightness) {
  final language = _languages[lang];
  if (language == null) return [TextSpan(text: lines.join('\n'))];
  return [
    for (final (index, line) in language.tokenize(lines).indexed) ...[
      if (index > 0) const TextSpan(text: '\n'),
      for (final token in line) TextSpan(text: token.content, style: _styleOf(token.tags, brightness)),
    ],
  ];
}

/// 从最具体的标签找起，都没有配色时用正文色。
TextStyle? _styleOf(List<Tag> tags, Brightness brightness) {
  for (final tag in tags.reversed) {
    for (Tag? at = tag; at != null; at = at.parent) {
      if (!_palette.containsKey(at)) continue;
      return switch (_palette[at]) {
        null => null,
        (final light, final dark) => TextStyle(color: brightness == Brightness.light ? light : dark),
      };
    }
  }
  return null;
}

/// 桌面端高亮用的 github-light 和 github-dark 的颜色，不随主题变。null 是正文色。
const _gray = (Color(0xff6a737d), Color(0xff6a737d));
const _blue = (Color(0xff005cc5), Color(0xff79b8ff));
const _navy = (Color(0xff032f62), Color(0xff9ecbff));
const _purple = (Color(0xff6f42c1), Color(0xffb392f0));
const _red = (Color(0xffd73a49), Color(0xfff97583));
const _green = (Color(0xff22863a), Color(0xff85e89d));
const _removed = (Color(0xffb31d28), Color(0xfffdaeb7));
const _selector = Tag('selector', parent: Tags.identifier);

final _palette = <Tag, (Color, Color)?>{
  Tags.comment: _gray,
  Tags.keyword: _red,
  Tags.literal: _blue,
  Tags.collectionLiteral: null,
  Tags.stringLiteral: _navy,
  Tags.stringEscape: _blue,
  Tags.stringInterpolation: null,
  Tags.identifier: null,
  Tags.specialIdentifier: _blue,
  Tags.property: _blue,
  Tags.function: _purple,
  const Tag('built-in', parent: Tags.function): _blue,
  Tags.type: _purple,
  Tags.builtInType: _blue,
  _selector: _purple,
  const Tag('type', parent: _selector): _green,
  Tags.punctuation: null,
  Tags.metadata: _blue,
  Tags.annotation: _purple,
  const Tag('range', parent: Tags.metadata): _purple,
  Tags.tag: _green,
  const Tag('heading', parent: Tags.tag): _blue,
  const Tag('strong', parent: Tags.tag): null,
  const Tag('emphasis', parent: Tags.tag): null,
  MarkupTags.inserted: _green,
  MarkupTags.removed: _removed,
  const Tag('to-file', parent: MarkupTags.heading): _green,
  const Tag('from-file', parent: MarkupTags.heading): _removed,
};
