import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:tenon_mobile/state/reply_data.dart';

void main() {
  final document = md.Document(blockSyntaxes: const [ReplySyntax()], encodeHtml: false);
  md.Node parse(String kind, String body, [String end = '```']) => document.parse('```ui $kind\n$body\n$end').single;
  const two = '名称 | 数值\n:--- | ---:\n';
  const three = '| 项目 | A | B |\n| --- | --- | --- |\n';

  test('无设置的数字卡保留原文、变化、转义竖线', () {
    const body = three + r'| 收入\|支出 | ¥12 | -5% |';
    final card = parse('stats', body) as ReplyData;
    expect(card.kind, ReplyKind.stats);
    expect(card.source, '```ui stats\n$body\n```');
    expect(card.rows.single, ['收入|支出', '¥12', '-5%']);
  });

  test('折线支持负数、千分位、单位、百分比和断点，未知设置忽略', () {
    const body = 'title: 本周\ntype: line\nunit: 次\nfuture: yes\n\n$three|一|-1,234.5 次|+20%|\n|二||0|';
    final card = parse('chart', body) as ReplyData;
    expect(card.title, '本周');
    expect(card.line, isTrue);
    expect(card.unit, '次');
    expect(card.values, [
      [-1234.5, 20],
      [null, 0],
    ]);
    final bar = parse('chart', '$two一 | 3') as ReplyData;
    expect(bar.line, isFalse);
    expect(bar.values.single, [3]);
  });

  test('用量可以超过总量，推荐列只按列名匹配', () {
    expect((parse('usage', '$three|额度|520|500|') as ReplyData).values.single, [520, 500]);
    const body = '$three|接入|**快**|[说明](https://example.org)|';
    expect((parse('compare', 'recommend: B\n\n$body') as ReplyData).recommended, 2);
    expect((parse('compare', 'recommend: C\n\n$body') as ReplyData).recommended, -1);
  });

  test('允许恰好达到上限，超限不截断', () {
    for (final (kind, limit) in [('stats', 12), ('chart', 60), ('usage', 20), ('compare', 30)]) {
      final body = three + ('|一|1|2|\n' * limit).trimRight();
      expect((parse(kind, body) as ReplyData).rows, hasLength(limit));
      expect((parse(kind, '$body\n|二|1|2|') as md.Element).tag, 'section');
    }
  });

  test('内层的示例保留原文，波浪线围栏照样认出', () {
    expect(document.parse('````\n```ui stats\n$two一|1\n```\n````').single, isNot(isA<ReplyData>()));
    expect(document.parse('~~~ui stats\n$two一|1\n~~~~').single, isA<ReplyData>());
  });

  test('引用和列表里的卡片，复制的原文不带外层前缀', () {
    const source = '~~~ui stats\n名称 | 数值\n:--- | ---:\n一 | 1\n~~~~';
    for (final (text, tag) in [
      ('> ${source.replaceAll('\n', '\n> ')}', 'blockquote'),
      ('- ${source.replaceAll('\n', '\n  ')}', 'ul'),
    ]) {
      md.Element node = document.parse(text).single as md.Element;
      expect(node.tag, tag);
      while (node is! ReplyData) {
        node = node.children!.single as md.Element;
      }
      expect(node.source, source);
    }
  });

  test('回执截在表格中间时也只显示标题或种类', () {
    final summary = md.Document(blockSyntaxes: [ReplySyntax(summary: (kind) => kind.name)], encodeHtml: false);
    expect(summary.parse('```ui chart\ntitle: 提交趋势\n\n|日|次数|').single.textContent, '提交趋势');
    expect(summary.parse('~~~ui usage\n|名称|已用|总量|').single.textContent, 'usage');
  });
}
