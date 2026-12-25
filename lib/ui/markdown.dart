import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'chat_link.dart';
import 'theme.dart';

/// 助手写的 Markdown。[small] 用于次要的内容，例如思考。[foreign] 表示是其他对话里写的原文。
class MarkdownText extends StatelessWidget {
  const MarkdownText(this.text, {super.key, this.small = false, this.foreign = false});

  final String text;
  final bool small;
  final bool foreign;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sizes = context.sizes;
    final body = small ? sizes.meta(colors.textSecondary) : sizes.body(colors.textBody);
    final strong = TextStyle(fontWeight: FontWeight.w600, color: small ? null : colors.textPrimary);
    final heading = small ? body.merge(strong) : sizes.title(colors.textPrimary);
    final table = small ? body : sizes.meta(colors.textBody);
    return ChatLinkTaps(
      child: MarkdownBody(
        data: text,
        inlineSyntaxes: [ChatLinkSyntax()],
        builders: {ChatLinkSyntax.tag: ChatLinkBuilder(foreign: foreign)},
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
          code: sizes.code(colors.textBody).copyWith(backgroundColor: colors.code),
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
          if (href == null) return;
          Clipboard.setData(ClipboardData(text: href));
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Strings.of(context).linkCopied)));
        },
        // 不替助手的回复加载网络图片。
        imageBuilder: (uri, _, alt) => Text(alt == null || alt.isEmpty ? '$uri' : alt, style: body),
      ),
    );
  }
}
