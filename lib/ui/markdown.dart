import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'theme.dart';

/// 等宽字体。iOS 没有名为 monospace 的字体。
const monospace = TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Menlo']);

/// 助手写的 Markdown。
class MarkdownText extends StatelessWidget {
  const MarkdownText(this.text, {super.key, this.size = 15, this.color});

  final String text;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final body = TextStyle(fontSize: size, height: 1.55, color: color ?? colors.textPrimary);
    TextStyle heading(double extra) => body.copyWith(fontSize: size + extra, fontWeight: FontWeight.w600);
    final box = BoxDecoration(
      color: colors.sunken,
      borderRadius: TenonRadius.md,
      border: Border.all(color: colors.borderDefault),
    );
    return MarkdownBody(
      data: text,
      // 组件自带的样式取自另一套 Theme，用到的都要写全。
      styleSheet: MarkdownStyleSheet(
        p: body,
        a: body.copyWith(color: colors.accent),
        h1: heading(4),
        h2: heading(3),
        h3: heading(1),
        h4: heading(0),
        h5: heading(0),
        h6: heading(0),
        em: const TextStyle(fontStyle: FontStyle.italic),
        strong: const TextStyle(fontWeight: FontWeight.w600),
        del: const TextStyle(decoration: TextDecoration.lineThrough),
        blockquote: body.copyWith(color: colors.textSecondary),
        blockquotePadding: const EdgeInsets.only(left: 12),
        blockquoteDecoration: BoxDecoration(
          border: Border(left: BorderSide(width: 2, color: colors.borderDefault)),
        ),
        code: monospace.copyWith(fontSize: size - 2, height: 1.5, color: body.color, backgroundColor: colors.sunken),
        codeblockPadding: const EdgeInsets.all(10),
        codeblockDecoration: box,
        listBullet: body,
        checkbox: body.copyWith(color: colors.accent),
        tableHead: body.copyWith(fontSize: size - 1.5, fontWeight: FontWeight.w600),
        tableBody: body.copyWith(fontSize: size - 1.5),
        tableBorder: TableBorder.all(color: colors.borderDefault),
        // 宽表格横向滚动，不挤成一列一字。
        tableColumnWidth: const IntrinsicColumnWidth(),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.borderDefault)),
        ),
      ),
      onTapLink: (_, href, _) {
        if (href == null) return;
        Clipboard.setData(ClipboardData(text: href));
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Strings.of(context).linkCopied)));
      },
      // 不替助手的回复加载网络图片。
      imageBuilder: (uri, _, alt) => Text(alt == null || alt.isEmpty ? '$uri' : alt, style: body),
    );
  }
}
