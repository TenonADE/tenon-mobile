import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/session_images.dart';
import 'chat_link.dart';
import 'request_rows.dart';
import 'session_picture.dart';
import 'theme.dart';

/// Agent 写的 Markdown。[small] 用于次要的内容，例如思考。[foreign] 表示是其他对话里写的原文。
class MarkdownText extends StatelessWidget {
  const MarkdownText(this.text, {super.key, this.small = false, this.foreign = false, this.images = false});

  final String text;
  final bool small;
  final bool foreign;
  final bool images;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sizes = context.sizes;
    final body = small ? sizes.meta(colors.textSecondary) : sizes.body(colors.textBody);
    final strong = TextStyle(fontWeight: FontWeight.w600, color: small ? null : colors.textPrimary);
    final heading = small ? body.merge(strong) : sizes.title(colors.textPrimary);
    final table = small ? body : sizes.meta(colors.textBody);
    final local = images && RequestScope.of(context).conversation.images.supported;
    void copyLink(String href) {
      Clipboard.setData(ClipboardData(text: href));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Strings.of(context).linkCopied)));
    }

    bool external(Uri uri) => !kIsWeb && isExternalImageUrl(uri);
    bool preview(Uri uri) =>
        imagePath.hasMatch(uri.path) &&
        (external(uri) || local && (uri.scheme.isEmpty || uri.scheme == 'file') && uri.host.isEmpty);
    return ChatLinkTaps(
      child: MarkdownBody(
        data: text,
        key: ValueKey((images, local)),
        inlineSyntaxes: [
          ChatLinkSyntax(imageLink: images ? preview : null),
          if (images && !kIsWeb) _WebImageSyntax(),
        ],
        builders: {ChatLinkSyntax.tag: ChatLinkBuilder(foreign: foreign)},
        syntaxHighlighter: _PlainCode(sizes.code(colors.textBody)),
        // 组件自带的样式取自另一套 Theme，用到的都要写全。
        styleSheet: MarkdownStyleSheet(
          p: body,
          a: body.copyWith(color: colors.link),
          h1: heading,
          h2: heading,
          h3: heading,
          h4: body.merge(strong),
          h5: body.merge(strong),
          h6: body.merge(strong),
          em: const TextStyle(fontStyle: FontStyle.italic),
          strong: strong,
          del: const TextStyle(decoration: TextDecoration.lineThrough),
          blockquote: body.copyWith(color: colors.textSecondary),
          blockquotePadding: const EdgeInsets.only(left: 12),
          blockquoteDecoration: BoxDecoration(
            border: Border(left: BorderSide(width: 2, color: colors.borderSubtle)),
          ),
          code: colors.inlineCode(sizes.code(colors.textBody)),
          codeblockPadding: const EdgeInsets.all(12),
          codeblockDecoration: BoxDecoration(color: colors.code, borderRadius: TenonRadius.md),
          listBullet: body,
          checkbox: body.copyWith(color: colors.link),
          tableHead: table.merge(strong),
          tableBody: table,
          tableBorder: TableBorder.all(color: colors.borderSubtle),
          // 宽表格横向滚动，不挤成一列一字。
          tableColumnWidth: const IntrinsicColumnWidth(),
          horizontalRuleDecoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.borderSubtle)),
          ),
        ),
        onTapLink: (_, href, _) {
          if (href != null) copyLink(href);
        },
        imageBuilder: (uri, _, alt) {
          final label = alt == null || alt.isEmpty ? '$uri' : alt;
          if (images && kIsWeb && isExternalImageUrl(uri)) {
            return GestureDetector(
              onTap: () => copyLink('$uri'),
              child: Text(label, style: body.copyWith(color: colors.link)),
            );
          }
          if (images && (external(uri) || preview(uri))) {
            try {
              final path = Uri.decodeComponent(uri.path);
              final name = label == '$uri' && path.split('/').last.isNotEmpty ? path.split('/').last : label;
              return external(uri) ? SessionPicture(name: name, url: uri) : SessionPicture(name: name, path: path);
            } on FormatException {
              // 无法解码的地址保留替代文字。
            }
          }
          return Text(label, style: body);
        },
      ),
    );
  }
}

/// 代码块用正文色，不跟着行内代码用强调色。
class _PlainCode extends SyntaxHighlighter {
  _PlainCode(this.style);

  final TextStyle style;

  @override
  TextSpan format(String source) => TextSpan(style: style, text: source);
}

/// 没有 Markdown 标记的图片网址。代码块与行内代码仍由 Markdown 自己处理。
class _WebImageSyntax extends md.InlineSyntax {
  _WebImageSyntax()
    : super(
        r'<?(https?://[^\s<>()]+?\.(?:png|jpe?g|webp|gif)(?:[?#][^\s<>()]*)?)(?=$|[\s>,，。！、) ])>?',
        caseSensitive: false,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element.empty('img')..attributes['src'] = match[1]!);
    return true;
  }
}
