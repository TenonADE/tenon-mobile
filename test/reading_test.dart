import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/chat_link.dart';
import 'package:tenon_mobile/ui/code_block.dart';
import 'package:tenon_mobile/ui/markdown.dart';

void main() {
  group('Codex 回复标记', () {
    const tag = '\uE200visualize\uE202{"path":"/work/message-colors.html"}\uE201';
    const cite = '\uE200cite\uE202turn0search1\uE202turn0search2\uE201';
    final document = md.Document(inlineSyntaxes: [CodexMarkerSyntax()], encodeHtml: false);
    md.Element first(String text) => document.parse(text).first as md.Element;

    test('HTML 文件链接保留标题、忽略 mode，引用不显示', () {
      final link = first(tag).children!.single as md.Element;
      expect(link.tag, 'a');
      expect(link.textContent, 'message-colors.html');
      expect(link.attributes['href'], '/work/message-colors.html');
      final named = first('\uE200visualize\uE202{"mode":"wide","title":"配色 [对比]","path":"a (1).html"}\uE201');
      expect(named.textContent, '配色 [对比]');
      expect((named.children!.single as md.Element).attributes['href'], 'a%20(1).html');
      expect(first('前$cite后').textContent, '前后');
    });

    test('回执和思考摘要只留标题，普通正文仍是链接，代码原样保留', () {
      const named = '\uE200visualize\uE202{"path":"a.html","title":"消息配色"}\uE201';
      final summary = md.Document(inlineSyntaxes: [CodexMarkerSyntax(summary: true)], encodeHtml: false);
      const text = '见$named$cite$tag。';
      expect(summary.parse(text).single.textContent, '见消息配色。');
      expect(summary.parse('`$tag`').single.textContent, tag);
      expect(CodexMarkerSyntax.summaryText(text), '见消息配色。');
      expect(CodexMarkerSyntax.summaryText('正文${named.substring(0, named.length - 1)}'), '正文');
      expect((first(named).children!.single as md.Element).tag, 'a');
    });

    test('未写完和无效的标记隐藏', () {
      for (final marker in [tag, cite]) {
        for (var i = 1; i < marker.length; i++) {
          expect(first('正文${marker.substring(0, i)}').textContent, '正文');
        }
      }
      expect(first('正文${tag.replaceFirst('/work', 'https://example.org')}').textContent, '正文');
      expect(first('\uE200visualize\uE202{\uE201后文').textContent, '后文');
    });

    test('围栏、缩进和行内代码保留标记', () {
      for (final text in ['~~~\n$tag\n~~~', '    $tag', '`$tag`', '`$cite`']) {
        expect(first(text).textContent.trim(), text.contains(tag) ? tag : cite);
      }
    });
  });

  test('句中的图片链接保留文字，缩略图在标点后，句尾链接和独立插图不重复', () {
    final document = md.Document(inlineSyntaxes: [ChatLinkSyntax(imageLink: (uri) => uri.path.endsWith('.png'))]);
    final nodes = document.parse('点[**横图**](a.png)或[竖图](b.png)。\n\n[文档](doc.md) [截图](c.png)\n![插图](d.png)');
    placeImageLinks(nodes);
    final paragraphs = nodes.cast<md.Element>();
    expect(paragraphs.first.textContent, '点横图或竖图。');
    final label = paragraphs.first.children!.whereType<md.Element>().first;
    expect((label.children!.first as md.Element).tag, 'strong');
    expect(paragraphs.last.textContent.trim(), '文档');
    for (final (i, names) in [
      ['a.png', 'b.png'],
      ['c.png', 'd.png'],
    ].indexed) {
      final images = paragraphs[i].children!.whereType<md.Element>().where((e) => e.tag == 'img');
      expect(images.map((e) => e.attributes['src']), names);
    }
  });

  test('加粗链接和软换行不中断句子，硬换行另起一行', () {
    final document = md.Document(inlineSyntaxes: [ChatLinkSyntax(imageLink: (uri) => uri.path.endsWith('.png'))]);
    final nodes = document.parse('请看 **[图片](a.png)** 再核对。\n\n可在[图片](b.png)\n里看到。\n\n[图片](c.png)  \n下一段');
    placeImageLinks(nodes);
    final paragraphs = nodes.cast<md.Element>();
    expect(paragraphs[0].textContent, '请看 图片 再核对。');
    expect(paragraphs[1].textContent, '可在图片\n里看到。');
    for (final paragraph in paragraphs.take(2)) {
      expect((paragraph.children!.last as md.Element).tag, 'img');
    }
    expect((paragraphs.last.children!.first as md.Element).tag, 'img');
  });

  group('代码块', () {
    test('标题用文件名，没有才用语言名', () {
      expect(codeInfo('ts', ''), (lang: 'ts', name: 'ts'));
      expect(codeInfo('TS', 'src/a.ts'), (lang: 'ts', name: 'src/a.ts'));
      expect(codeInfo('ts', 'title="b c.ts"'), (lang: 'ts', name: 'b c.ts'));
      expect(codeInfo('ts:src/a.ts', ''), (lang: 'ts', name: 'src/a.ts'));
      expect(codeInfo('', ''), (lang: '', name: ''));
    });

    test('高亮不改代码，深浅色各一套，不认识的语言是纯文本', () {
      const lines = ['// 注释', 'const a = "x";'];
      String text(List<TextSpan> spans) => spans.map((span) => span.text).join();
      Color? color(List<TextSpan> spans, String of) => spans.firstWhere((span) => span.text == of).style?.color;
      for (final lang in ['ts', 'tsx', 'py', 'sh', 'json', 'diff', 'yaml', 'html', 'brainfuck', '']) {
        expect(text(highlight(lines, lang, Brightness.light)), lines.join('\n'), reason: lang);
      }
      expect(color(highlight(lines, 'ts', Brightness.light), 'const'), const Color(0xffd73a49));
      expect(color(highlight(lines, 'ts', Brightness.dark), 'const'), const Color(0xfff97583));
      expect(highlight(lines, 'brainfuck', Brightness.light), hasLength(1));
    });
  });

  test('按空行分块，代码围栏、列表和引用不拆开', () {
    expect(splitMarkdownBlocks('a\n\nb'), ['a\n', 'b']);
    expect(splitMarkdownBlocks('```\na\n\nb\n```\n\nc'), ['```\na\n\nb\n```\n', 'c']);
    expect(splitMarkdownBlocks('- a\n\n- b\n\n  c'), ['- a\n\n- b\n\n  c']);
    expect(splitMarkdownBlocks(''), ['']);
  });
}
