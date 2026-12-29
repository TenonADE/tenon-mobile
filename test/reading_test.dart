import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/code_block.dart';
import 'package:tenon_mobile/ui/markdown.dart';

void main() {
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
