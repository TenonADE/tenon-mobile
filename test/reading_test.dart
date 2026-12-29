import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/timeline.dart';
import 'package:tenon_mobile/ui/code_block.dart';
import 'package:tenon_mobile/ui/markdown.dart';
import 'package:tenon_mobile/ui/request_rows.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'items.dart';

class _Browser extends UrlLauncherPlatform {
  final opened = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    expect(options.mode, PreferredLaunchMode.externalApplication);
    opened.add(url);
    return true;
  }
}

/// [count] 行代码，每行写着行号。
String _code(int count, {int from = 1}) => [for (var i = from; i < from + count; i++) 'line$i();'].join('\n');

void main() {
  late StateSetter rebuild;
  late List<String> copied;
  late _Browser browser;
  late FocusNode input;
  final conversation = Conversation(
    DaemonClient(
      dial: (_, _) => null,
      onStatus: (_, _) {},
      onRoutes: (_) {},
      onListChanged: (_) {},
      onActivities: (_) {},
    ),
    's',
  );

  Future<void> show(WidgetTester tester, Timeline timeline) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    addTearDown(tester.view.reset);
    copied = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    UrlLauncherPlatform.instance = browser = _Browser();
    input = FocusNode();
    addTearDown(input.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: themeOf(Brightness.light, TenonColors.light, const TenonSizes(TextStep.standard)),
        locale: const Locale('zh'),
        localizationsDelegates: const [Strings.delegate, ...GlobalMaterialLocalizations.delegates],
        supportedLocales: Strings.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: StatefulBuilder(
                  builder: (_, setState) {
                    rebuild = setState;
                    return RequestScope(
                      conversation: conversation,
                      online: true,
                      live: true,
                      where: '',
                      nameOf: (_) => null,
                      child: TimelineView(timeline),
                    );
                  },
                ),
              ),
              TextField(focusNode: input),
            ],
          ),
        ),
      ),
    );
    // 排版后才知道有没有满一屏，不满时再排一次。
    await tester.pump();
    await tester.pump();
  }

  Timeline done(List<SessionItem> items) => Timeline(snapshot(0, items));
  AgentMessageItem reply(String text, {String id = 'a'}) => agent(id, text, status: ItemStatus.completed);

  /// 点链接里的文字，不点整段的中间。
  Offset at(WidgetTester tester, String text) =>
      tester.getRect(find.textContaining(text)).centerLeft + const Offset(8, 0);

  bool selecting() => find.text('复制').evaluate().isNotEmpty;

  group('选字', () {
    testWidgets('右键回复和长按一样选中单词并显示复制菜单', (tester) async {
      await show(tester, done([reply('hello world')]));
      await tester.tapAt(at(tester, 'hello'), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(selecting(), isTrue);
      await tester.tap(find.text('复制'));
      expect(copied, ['hello']);
    }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

    testWidgets('长按回复选一个词，全选后各段分行复制，不带行号和按钮', (tester) async {
      await show(tester, done([reply('hello world\n\n- 第一项\n- 第二项\n\n```ts\nconst a = 1;\nconst b = 2;\n```')]));
      await tester.longPressAt(at(tester, 'hello'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制'));
      await tester.pumpAndSettle();
      expect(copied, ['hello']);
      expect(selecting(), isFalse);
      await tester.longPressAt(at(tester, 'hello'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制'));
      expect(copied.last, 'hello world\n• 第一项\n• 第二项\nconst a = 1;\nconst b = 2;');
    }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

    testWidgets('我发的消息和展开后的长消息也能选，收起时不能', (tester) async {
      final long = [for (var i = 0; i < 30; i++) 'row$i'].join('\n');
      await show(tester, done([user('u', 'short text'), user('v', long)]));
      await tester.longPressAt(at(tester, 'short'));
      await tester.pumpAndSettle();
      expect(selecting(), isTrue);
      await tester.tapAt(const Offset(5, 5));
      await tester.tap(find.text('展开全部'));
      await tester.pumpAndSettle();
      await tester.longPress(find.textContaining('row0'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制'));
      expect(copied.single, startsWith('row'));
    });

    testWidgets('点正文和拖动列表不抢输入框的焦点，选中后才取得', (tester) async {
      await show(tester, done([for (var i = 0; i < 40; i++) reply('text $i', id: 'a$i')]));
      input.requestFocus();
      await tester.pump();
      await tester.tapAt(at(tester, 'text 39'));
      await tester.pumpAndSettle();
      expect(input.hasFocus, isTrue);
      final drag = await tester.startGesture(at(tester, 'text 38'));
      await tester.pump(const Duration(milliseconds: 200));
      await drag.moveBy(const Offset(0, 60));
      await drag.moveBy(const Offset(0, 60));
      await drag.up();
      await tester.pumpAndSettle();
      expect(input.hasFocus, isTrue);
      expect(selecting(), isFalse);
      await tester.longPressAt(at(tester, 'text 30'));
      await tester.pumpAndSettle();
      expect(selecting(), isTrue);
      expect(input.hasFocus, isFalse);
      // 同时只选一条。
      await tester.longPressAt(at(tester, 'text 32'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制'));
      expect(copied, ['text']);
    });

    testWidgets('选中后从别处滚动列表，选中的不变', (tester) async {
      await show(
        tester,
        done([for (var i = 0; i < 40; i++) i.isEven ? user('u$i', 'mine $i') : reply('text $i', id: 'a$i')]),
      );
      for (final text in ['mine 38', 'text 37']) {
        await tester.longPressAt(at(tester, text));
        await tester.pumpAndSettle();
        await tester.dragFrom(tester.getCenter(find.text('text 35')), const Offset(0, 100));
        await tester.pumpAndSettle();
        expect(selecting(), isTrue, reason: text);
        await tester.tap(find.text('复制'));
        await tester.pumpAndSettle();
        expect(copied.last, text.split(' ').first);
      }
    });

    testWidgets('选中前面的段落时，后面继续输出不影响', (tester) async {
      final timeline = Timeline(snapshot(0, [agent('a', 'hello world\n\nsecond')], running: 't'));
      await show(tester, timeline);
      await tester.longPressAt(at(tester, 'hello'));
      // 正在处理的动画不会停。
      await tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 10; i++) {
        timeline.apply(delta(i + 1, 'a', '\n\nmore $i'));
        await tester.pump();
      }
      await tester.tap(find.text('复制'));
      expect(copied, ['hello']);
    });
  });

  group('链接', () {
    testWidgets('点网址用系统浏览器打开，长按复制地址，不选字', (tester) async {
      await show(tester, done([reply('[**docs**](https://example.com/a?b=1)')]));
      await tester.tapAt(at(tester, 'docs'));
      await tester.pumpAndSettle();
      expect(browser.opened, ['https://example.com/a?b=1']);
      expect(copied, isEmpty);
      await tester.longPressAt(at(tester, 'docs'));
      await tester.pumpAndSettle();
      expect(copied, ['https://example.com/a?b=1']);
      expect(find.text('链接已复制'), findsOneWidget);
      expect(selecting(), isFalse);
      expect(browser.opened, hasLength(1));
    });

    testWidgets('地址写在文末的链接能打开，地址本身不显示', (tester) async {
      await show(tester, done([reply('[文档][1] 在这。\n\n```\na[0]\n```\n\n完。\n\n[1]: https://example.com/a')]));
      expect(find.textContaining('example.com'), findsNothing);
      await tester.tapAt(at(tester, '文档'));
      await tester.pumpAndSettle();
      expect(browser.opened, ['https://example.com/a']);
    });

    for (final href in ['/Users/me/a.ts', 'file:///etc/hosts', 'mailto:a@example.com', 'javascript:alert(1)']) {
      testWidgets('$href 不打开，点了只复制', (tester) async {
        await show(tester, done([reply('[target]($href)')]));
        await tester.tapAt(at(tester, 'target'));
        await tester.pumpAndSettle();
        expect(browser.opened, isEmpty);
        expect(copied, [href]);
      });
    }
  });

  group('代码块', () {
    /// 显示出来的代码，不含行号。
    String shown(WidgetTester tester) => tester
        .widgetList<Text>(find.descendant(of: find.byType(CodeBlock), matching: find.byType(Text)))
        .firstWhere((text) => text.textSpan != null)
        .textSpan!
        .toPlainText();

    testWidgets('写明语言，长代码收起到 7 行，复制的是全部', (tester) async {
      await show(tester, done([reply('```ts\n${_code(21)}\n```')]));
      expect(find.text('ts'), findsOneWidget);
      expect(shown(tester), _code(7));
      expect(find.byTooltip('收起代码'), findsNothing);
      await tester.tap(find.byTooltip('复制').first);
      expect(copied, [_code(21)]);
      await tester.tap(find.text('再显示 14 行'));
      await tester.pump();
      expect(shown(tester), _code(21));
      await tester.tap(find.byTooltip('收起代码'));
      await tester.pump();
      expect(shown(tester), _code(7));
    });

    testWidgets('20 行以内不收起，没写语言时也能复制', (tester) async {
      await show(tester, done([reply('```\n${_code(20)}\n```')]));
      expect(shown(tester), _code(20));
      expect(find.textContaining('再显示'), findsNothing);
      await tester.tap(find.byTooltip('复制').first);
      expect(copied, [_code(20)]);
    });

    testWidgets('看着它输出的不收起，之前展开和收起的都不变', (tester) async {
      final old = '```ts\n${_code(30)}\n```';
      final timeline = Timeline(
        snapshot(0, [
          AgentMessageItem(id: 'old', turnId: 'before', status: ItemStatus.completed, text: old),
          user('u', '继续'),
          agent('new', '```py'),
        ], running: 't'),
      );
      await show(tester, timeline);
      await tester.tap(find.text('再显示 23 行'));
      await tester.pump();
      expect(shown(tester), _code(30));
      timeline.apply(delta(1, 'new', '\n${_code(25, from: 100)}'));
      await tester.pump();
      final blocks = find.byType(CodeBlock, skipOffstage: false);
      final state = tester.state(blocks.first);
      timeline.apply(delta(2, 'new', '\n${_code(5, from: 200)}\n```\n\n好了'));
      await tester.pump();
      expect(find.textContaining('再显示'), findsNothing);
      expect(find.byTooltip('收起代码', skipOffstage: false), findsNWidgets(blocks.evaluate().length));
      expect(tester.state(blocks.first), same(state));
      rebuild(() => timeline.apply(ended(3, 't')));
      await tester.pumpAndSettle();
      expect(find.textContaining('再显示'), findsNothing);
    });

    testWidgets('长行横向滚动，不选字，也不带动列表', (tester) async {
      await show(
        tester,
        done([for (var i = 0; i < 5; i++) reply('```ts\n${'long' * 60}\n${_code(9)}\n```', id: 'a$i')]),
      );
      final list = tester.widget<CustomScrollView>(find.bySubtype<CustomScrollView>()).controller!.position;
      final code = find.descendant(of: find.byType(CodeBlock).last, matching: find.byType(Scrollable));
      final before = list.pixels;
      await tester.dragFrom(tester.getCenter(code), const Offset(-150, 0));
      await tester.pumpAndSettle();
      expect(tester.state<ScrollableState>(code).position.pixels, greaterThan(100));
      expect(list.pixels, before);
      expect(selecting(), isFalse);
      // 代码块里竖着拖仍是滚动列表。
      final top = tester.getTopLeft(code).dy;
      await tester.dragFrom(tester.getCenter(code), const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(code).dy, greaterThan(top + 100));
    }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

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
