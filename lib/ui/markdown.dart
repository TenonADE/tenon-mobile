import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/session_images.dart';
import 'chat_link.dart';
import 'code_block.dart';
import 'files_page.dart';
import 'question_card.dart';
import 'reply_card.dart';
import 'request_rows.dart';
import 'selectable_body.dart';
import 'session_picture.dart';
import 'theme.dart';

/// Agent 写的 Markdown。[small] 用于次要的内容，例如思考。[foreign] 表示是其他对话里写的原文。
///
/// [id] 用来记住代码块有没有展开，[live] 是刚看着输出的回复。
class MarkdownText extends StatelessWidget {
  const MarkdownText(
    this.text, {
    super.key,
    this.id,
    this.live = false,
    this.small = false,
    this.foreign = false,
    this.images = false,
    this.summary = false,
    this.noteImage,
    this.selectable = true,
  });

  final String text;
  final String? id;
  final bool live;
  final bool small;
  final bool foreign;
  final bool images;
  final bool summary;
  final Widget Function(String path)? noteImage;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sizes = context.sizes;
    final body = small ? sizes.meta(colors.textSecondary) : sizes.body(colors.textBody);
    final strong = TextStyle(fontWeight: FontWeight.w600, color: small ? null : colors.textPrimary);
    final heading = small ? body.merge(strong) : sizes.title(colors.textPrimary);
    final table = small ? body : sizes.meta(colors.textBody);
    final style = MarkdownStyleSheet(
      textScaler: MediaQuery.textScalerOf(context),
      blockSpacing: _spacing,
      p: body,
      pPadding: EdgeInsets.zero,
      a: body.copyWith(color: colors.link),
      h1: heading,
      h1Padding: EdgeInsets.zero,
      h2: heading,
      h2Padding: EdgeInsets.zero,
      h3: heading,
      h3Padding: EdgeInsets.zero,
      h4: body.merge(strong),
      h4Padding: EdgeInsets.zero,
      h5: body.merge(strong),
      h5Padding: EdgeInsets.zero,
      h6: body.merge(strong),
      h6Padding: EdgeInsets.zero,
      em: const TextStyle(fontStyle: FontStyle.italic),
      strong: strong,
      del: const TextStyle(decoration: TextDecoration.lineThrough),
      blockquote: body.copyWith(color: colors.textSecondary),
      blockquotePadding: const EdgeInsets.only(left: 12),
      blockquoteDecoration: BoxDecoration(
        border: Border(left: BorderSide(width: 2, color: colors.borderSubtle)),
      ),
      code: colors.inlineCode(sizes.code(colors.textBody)),
      codeblockDecoration: replyBlock(context),
      listIndent: 24,
      listBullet: body,
      listBulletPadding: const EdgeInsets.only(right: 4),
      checkbox: body.copyWith(color: colors.link),
      tableHead: table.merge(strong),
      tableHeadAlign: TextAlign.center,
      tableBody: table,
      tableBorder: TableBorder.all(color: colors.borderSubtle),
      tablePadding: const EdgeInsets.only(bottom: 12),
      tableCellsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      // 宽表格横向滚动，不挤成一列一字。
      tableColumnWidth: const IntrinsicColumnWidth(),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.borderSubtle)),
      ),
    );
    final replyId = images && RequestScope.of(context).conversation.images.supported ? id : null;
    final blocks = noteImage == null ? markdownSections(text) : [text];
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: _spacing,
      children: [
        for (final (index, block) in blocks.indexed)
          _Block(
            block,
            key: ValueKey((index, images, replyId)),
            id: id == null ? null : '$id/$index',
            live: live,
            style: style,
            foreign: foreign,
            images: images,
            summary: summary,
            noteImage: noteImage,
            replyId: replyId,
          ),
      ],
    );
    // 内嵌横滚条不贴屏幕底边，不能再按系统安全区往上挪。
    final child = MediaQuery.removePadding(context: context, removeBottom: true, child: content);
    return ChatLinkTaps(child: selectable ? SelectableBody(child: child) : child);
  }

  static const _spacing = 8.0;
  static final _linkTarget = RegExp(r'^ {0,3}\[[^\]\n]+\]:[ \t]*\S+.*$', multiLine: true);
}

/// 分段展示时保留文末的引用式链接。
List<String> markdownSections(String text) {
  final targets = MarkdownText._linkTarget.allMatches(text).map((match) => match[0]).join('\n');
  final blocks = splitMarkdownBlocks(text);
  if (targets.isEmpty) return blocks;
  return [for (final block in blocks) block.contains('[') ? '$targets\n\n$block' : block];
}

/// 在代码围栏之外的空行处断开，规则和桌面端一致。流式输出时只有最后一块重新解析，前面的不动。
List<String> splitMarkdownBlocks(String text) {
  final fencePattern = RegExp(r'^ {0,3}(`{3,}|~{3,})');
  final continues = RegExp(r'^(?:[ \t]|[-*+][ \t]|\d{1,9}[.)][ \t]|>)');
  final lines = text.split('\n');
  final blocks = <String>[];
  var start = 0;
  String? fence;
  for (final (index, line) in lines.indexed) {
    if (fencePattern.firstMatch(line)?[1] case final marker?) {
      if (fence == null) {
        fence = marker;
      } else if (marker[0] == fence[0] && marker.length >= fence.length) {
        fence = null;
      }
    }
    final next = lines.elementAtOrNull(index + 1);
    // 下一行缩进、是列表项或引用时，还是同一块。
    if (fence == null &&
        line.trim().isEmpty &&
        index > start &&
        next != null &&
        next.trim().isNotEmpty &&
        !continues.hasMatch(next)) {
      blocks.add(lines.sublist(start, index + 1).join('\n'));
      start = index + 1;
    }
  }
  return blocks..add(lines.sublist(start).join('\n'));
}

/// 句中的图片链接保留文字，预览放在这段话之后。单独的插图和下一级列表仍在原处。
void placeImageLinks(List<md.Node> nodes) {
  for (final node in nodes.whereType<md.Element>()) {
    final children = node.children;
    if (children == null) continue;
    placeImageLinks(children);
    if (node.tag != 'p' && node.tag != 'li') continue;
    final result = <md.Node>[];
    final links = <(List<md.Node>, int, ImageLink)>[];
    var continued = false;
    void flush() {
      if (continued) {
        for (final (siblings, index, image) in links) {
          siblings[index] = image.link;
          result.add(image);
        }
      }
      links.clear();
      continued = false;
    }

    void scan(md.Node child, List<md.Node> siblings, int index) {
      if (child is ImageLink) {
        links.add((siblings, index, child));
      } else if (child is md.Element && const {'strong', 'em', 'del'}.contains(child.tag)) {
        final parts = child.children!;
        for (var i = 0; i < parts.length; i++) {
          scan(parts[i], parts, i);
        }
      } else if (child is md.Element && const {'br', 'img', 'ol', 'ul', 'p'}.contains(child.tag)) {
        flush();
      } else if (links.isNotEmpty && (child is! md.Text || child.text.trim().isNotEmpty)) {
        continued = true;
      }
    }

    for (final child in children) {
      scan(child, result, result.length);
      result.add(child);
    }
    flush();
    if (result.length != children.length) {
      children
        ..clear()
        ..addAll(result);
    }
  }
}

/// 一块 Markdown，内容和样式没变时不重新解析。
class _Block extends StatefulWidget {
  const _Block(
    this.text, {
    super.key,
    required this.id,
    required this.live,
    required this.style,
    required this.foreign,
    required this.images,
    required this.summary,
    required this.noteImage,
    required this.replyId,
  });

  final String text;
  final String? id;
  final bool live;
  final MarkdownStyleSheet style;
  final bool foreign;
  final bool images;
  final bool summary;
  final Widget Function(String path)? noteImage;

  /// 只给支持取图的电脑发送回复编号，不包含代码块序号。
  final String? replyId;

  @override
  State<_Block> createState() => _BlockState();
}

class _BlockState extends State<_Block> implements MarkdownBuilderDelegate {
  final _links = <GestureRecognizer>[];
  late List<Widget> _children;

  @override
  void initState() {
    super.initState();
    _parse();
  }

  @override
  void didUpdateWidget(_Block old) {
    super.didUpdateWidget(old);
    if (widget.text != old.text || widget.style != old.style || widget.summary != old.summary) _parse();
  }

  @override
  void dispose() {
    _disposeLinks();
    super.dispose();
  }

  void _disposeLinks() {
    for (final link in _links) {
      link.dispose();
    }
    _links.clear();
  }

  void _parse() {
    _disposeLinks();
    final _Block(:text, :id, :live, :style, :foreign, :images) = widget;
    final document = md.Document(
      inlineSyntaxes: [
        if (widget.noteImage == null) ChatLinkSyntax(imageLink: images ? _preview : null),
        if (text.contains('\uE200')) CodexMarkerSyntax(summary: widget.summary),
        if (images && !kIsWeb) _WebImageSyntax(),
      ],
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    );
    final nodes = document.parse(text);
    if (images && text.contains('[')) placeImageLinks(nodes);
    _children = MarkdownBuilder(
      delegate: this,
      selectable: false,
      styleSheet: style,
      imageDirectory: null,
      imageBuilder: _image,
      checkboxBuilder: null,
      bulletBuilder: null,
      builders: {
        ChatLinkSyntax.tag: ChatLinkBuilder(foreign: foreign),
        'pre': CodeBlockBuilder(id: id, live: live),
      },
      paddingBuilders: const {},
      listItemCrossAxisAlignment: MarkdownListItemCrossAxisAlignment.baseline,
      fitContent: true,
    ).build(nodes);
  }

  bool _external(Uri uri) => !kIsWeb && isExternalImageUrl(uri);

  bool _preview(Uri uri) =>
      imagePath.hasMatch(uri.path) &&
      (_external(uri) || widget.replyId != null && (uri.scheme.isEmpty || uri.scheme == 'file') && uri.host.isEmpty);

  Widget _image(Uri uri, String? _, String? alt) {
    final body = widget.style.p!;
    final label = alt == null || alt.isEmpty ? '$uri' : alt;
    if (widget.noteImage case final build?) {
      if (uri.hasScheme || uri.hasAuthority || uri.hasAbsolutePath || uri.hasQuery || uri.hasFragment) {
        return Text(label, style: body);
      }
      return build(uri.path);
    }
    if (widget.images && kIsWeb && isExternalImageUrl(uri)) {
      return GestureDetector(
        onTap: () => _copy('$uri'),
        child: Text(label, style: widget.style.a),
      );
    }
    if (widget.images && (_external(uri) || _preview(uri))) {
      try {
        final path = Uri.decodeComponent(uri.path);
        final name = label == '$uri' && path.split('/').last.isNotEmpty ? path.split('/').last : label;
        final external = _external(uri);
        final picture = external
            ? SessionPicture(name: name, url: uri)
            : SessionPicture(name: name, path: path, replyId: widget.replyId);
        // Markdown 的行内元素放在 Wrap 里。占满这一行，避免缩略图接在短句末尾。
        return Align(
          alignment: Alignment.centerLeft,
          heightFactor: 1,
          child: external || widget.foreign
              ? picture
              : Builder(builder: (context) => Wrap(children: [picture, ?fileButton(context, path)])),
        );
      } on FormatException {
        // 无法解码的地址保留替代文字。
      }
    }
    return Text(label, style: body);
  }

  void _copy(String href) {
    Clipboard.setData(ClipboardData(text: href));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Strings.of(context).linkCopied)));
  }

  /// 网址交给系统，当前对话目录的文件交给文件面板，其他地址只复制。
  void _open(String href) {
    final url = RegExp('^https?://', caseSensitive: false).hasMatch(href) ? Uri.tryParse(href) : null;
    if (url != null) {
      openUrl(url, Strings.of(context), ScaffoldMessenger.of(context));
      return;
    }
    if (widget.foreign || !openFileLink(context, href)) _copy(href);
  }

  @override
  GestureRecognizer createLink(String text, String? href, String title) {
    final link = _LinkRecognizer();
    if (href != null && (widget.noteImage == null || safeUrl(href) != null)) {
      link
        ..onTap = (() => _open(href))
        ..press.onLongPress = () => _copy(href);
    }
    _links.add(link);
    return link;
  }

  /// 代码块由 [CodeBlockBuilder] 显示。
  @override
  TextSpan formatText(MarkdownStyleSheet styleSheet, String code) => TextSpan(text: code);

  @override
  Widget build(BuildContext context) => _children.length == 1
      ? _children.single
      : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: _children);
}

/// 点按和长按分开处理。它比外层的选字先收到触摸，所以在链接上长按是复制地址，不选字。
class _LinkRecognizer extends TapGestureRecognizer {
  final press = LongPressGestureRecognizer();

  @override
  void addPointer(PointerDownEvent event) {
    super.addPointer(event);
    press.addPointer(event);
  }

  @override
  void dispose() {
    press.dispose();
    super.dispose();
  }
}

/// 行内代码和代码块由 Markdown 原样保留。标题只作文本，文件交给现有链接入口。
class CodexMarkerSyntax extends md.InlineSyntax {
  CodexMarkerSyntax({this.summary = false}) : super(r'\uE200([^\uE200\uE201]*)(\uE201|$)', startCharacter: 0xE200);

  final bool summary;

  /// Domo 列表的活动短文已是纯文本，不再按 Markdown 解析。
  static String summaryText(String text) {
    if (!text.contains('\uE200')) return text;
    final syntax = CodexMarkerSyntax(summary: true);
    return text.replaceAllMapped(syntax.pattern, (match) => syntax._node(match)?.textContent ?? '').trim();
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    if (_node(match) case final node?) parser.addNode(node);
    return true;
  }

  md.Node? _node(Match match) {
    final marker = match[1]!;
    final complete = match[2]!.isNotEmpty;
    if (!complete && ('visualize'.startsWith(marker) || 'cite'.startsWith(marker))) return null;
    if (marker.startsWith('cite\uE202')) return null;
    const prefix = 'visualize\uE202';
    if (!marker.startsWith(prefix)) return md.Text(match[0]!);
    if (!complete) return null;
    try {
      final data = jsonDecode(marker.substring(prefix.length));
      if (data is! Map) return null;
      final title = data['title'];
      final name = title is String ? title.trim() : '';
      if (summary) return name.isEmpty ? null : md.Text(name);
      final path = data['path'];
      if (path is! String ||
          !RegExp(r'\.html?$', caseSensitive: false).hasMatch(path) ||
          path.contains(RegExp(r'[:?#\x00\r\n]|^//'))) {
        return null;
      }
      return md.Element.text('a', name.isEmpty ? path.split('/').last : name)
        ..attributes['href'] = path.split('/').map(Uri.encodeComponent).join('/');
    } on FormatException {
      return null;
    }
  }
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
