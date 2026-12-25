import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/timeline.dart';
import 'package:tenon_mobile/ui/item_rows.dart';
import 'package:tenon_mobile/ui/reply_card.dart';
import 'package:tenon_mobile/ui/step_rows.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'items.dart';

void main() {
  late StateSetter rebuild;
  var older = OlderPage.idle;
  final loads = <bool>[];

  setUp(() {
    older = OlderPage.idle;
    loads.clear();
  });

  Future<void> show(WidgetTester tester, Timeline timeline) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: themeOf(Brightness.light, TenonColors.light, const TenonSizes(TextStep.standard)),
        locale: const Locale('zh'),
        localizationsDelegates: const [Strings.delegate, ...GlobalMaterialLocalizations.delegates],
        supportedLocales: Strings.supportedLocales,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              rebuild = setState;
              return TimelineView(timeline, older: older, loadOlder: ({bool retry = false}) => loads.add(retry));
            },
          ),
        ),
      ),
    );
    // 排版后才知道有没有满一屏。
    await tester.pump();
  }

  /// 60 条已结束的消息，最后一条正在输出。
  Timeline streaming() =>
      Timeline(snapshot(0, [for (var i = 0; i < 60; i++) user('u$i', '第 $i 条'), agent('last', '开头')], running: 't'));

  /// 收到 20 段增量和一条新内容。
  Future<void> grow(WidgetTester tester, Timeline timeline, int seq) async {
    for (var i = 0; i < 20; i++) {
      timeline.apply(delta(seq + i, 'last', '\n\n第 ${seq + i} 段'));
      await tester.pump();
    }
    rebuild(() => timeline.apply(added(seq + 20, command('c$seq', 'ls'))));
    await tester.pump();
  }

  testWidgets('打开时停在底部，新内容自动跟随', (tester) async {
    final timeline = streaming();
    await show(tester, timeline);
    expect(find.text('开头'), findsOneWidget);
    await grow(tester, timeline, 1);
    expect(find.text('第 20 段').hitTestable(), findsOneWidget);
    expect(find.byTooltip('回到底部'), findsNothing);
  });

  testWidgets('往上翻时位置不动，点按钮回到底部继续跟随', (tester) async {
    final timeline = streaming();
    await show(tester, timeline);
    await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 400));
    await tester.pump(const Duration(seconds: 1));
    final anchor = find.text('第 50 条');
    final before = tester.getTopLeft(anchor);
    await grow(tester, timeline, 1);
    expect(tester.getTopLeft(anchor), before);

    await tester.tap(find.byTooltip('回到底部'));
    await tester.pump();
    expect(find.text('第 20 段').hitTestable(), findsOneWidget);
    await grow(tester, timeline, 100);
    expect(find.text('第 119 段').hitTestable(), findsOneWidget);
  });

  /// 各张卡片里的文字，按从上到下。
  List<List<String>> cards(WidgetTester tester) {
    final parts = find.byType(ReplyCard).evaluate().toList()
      ..sort(
        (a, b) =>
            tester.getTopLeft(find.byWidget(a.widget)).dy.compareTo(tester.getTopLeft(find.byWidget(b.widget)).dy),
      );
    final all = <List<String>>[];
    for (final part in parts) {
      if ((part.widget as ReplyCard).first) all.add([]);
      final texts = find.descendant(of: find.byWidget(part.widget), matching: find.byType(RichText));
      all.last.addAll([
        for (final text in tester.widgetList<RichText>(texts))
          if (text.text.toPlainText() case final plain when !RegExp('[\ue000-\uf8ff]').hasMatch(plain)) plain,
      ]);
    }
    return all;
  }

  testWidgets('一轮回复一张卡片，不属于任何一轮的说明跟着上一轮，不把两轮连起来', (tester) async {
    final timeline = Timeline(
      snapshot(0, [
        user('u1', '第一句', turnId: 't1'),
        agent('a1', '查一下', turnId: 't1'),
        agent('a2', '查完了', turnId: 't1'),
        const NoticeItem(id: 'n', status: 'completed', text: '一条说明'),
        agent('b1', '后台跑完了', turnId: 't2'),
      ]),
    );
    await show(tester, timeline);
    expect(cards(tester), [
      ['查一下', '查完了', '一条说明'],
      ['后台跑完了'],
    ]);

    // 新一轮刚开始，还没有内容。
    rebuild(() => timeline.apply(started(1, 't3')));
    await tester.pump();
    expect(cards(tester).last, ['正在处理…']);
    rebuild(() => timeline.apply(added(2, agent('c1', '第三轮', turnId: 't3'))));
    await tester.pump();
    expect(cards(tester).last, ['第三轮', '正在处理…']);
  });

  testWidgets('插件唤醒和话题交回单独成卡，插件唤醒的那一轮里的插话仍是我的消息', (tester) async {
    final timeline = Timeline(snapshot(0, [agent('a', '上一轮')]))
      ..apply(
        TurnStarted(
          sessionId: 's',
          seq: 1,
          turn: Turn.fromJson({
            ...turn('w', ExecutionStatus.running).toJson(),
            'origin': {'kind': 'plugin', 'pluginId': 'lead'},
          }),
        ),
      )
      ..apply(added(2, user('wake', '有任务做完了', turnId: 'w')))
      ..apply(added(3, agent('b', '看一下结果', turnId: 'w')))
      ..apply(added(4, user('steer', '先别急', turnId: 'w')))
      ..apply(added(5, agent('c', '好', turnId: 'w')))
      ..apply(
        added(
          6,
          const TopicResultItem(
            id: 'r',
            status: 'completed',
            topicSessionId: 'topic',
            mainSessionId: 's',
            revision: 1,
            conclusion: '用第二个方案',
            recordPath: '/topics/a',
          ),
        ),
      )
      ..apply(ended(7, 'w'))
      ..apply(added(8, agent('d', '收到', turnId: 'x')));
    await show(tester, timeline);
    final all = cards(tester);
    expect(all, hasLength(6));
    expect(all[1], contains('有任务做完了'));
    expect(
      [all[2], all[3], all[5]],
      [
        ['看一下结果'],
        ['好'],
        ['收到'],
      ],
    );
    expect(find.descendant(of: find.byType(Bubble), matching: find.text('先别急')), findsOneWidget);
  });

  testWidgets('“回到底部”不挡步骤的图标，点图标可以展开', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    addTearDown(tester.view.reset);
    final timeline = Timeline(
      snapshot(0, [
        for (var i = 0; i < 40; i++) ...[user('u$i', '第 $i 条'), command('c$i', 'ls', output: '文件')],
      ]),
    );
    await show(tester, timeline);
    await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 1500));
    await tester.pumpAndSettle();
    final button = find.byTooltip('回到底部').hitTestable();
    expect(button, findsOneWidget);

    // 让一个步骤的图标和按钮一样高。
    final icons = find.byType(ToolChip);
    final offset = tester.getCenter(button).dy - tester.getCenter(icons.hitTestable().first).dy;
    final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    position.jumpTo(position.pixels - offset);
    await tester.pumpAndSettle();
    final y = tester.getCenter(button).dy;
    final icon = List.generate(
      icons.evaluate().length,
      (i) => tester.getCenter(icons.at(i)),
    ).firstWhere((center) => (center.dy - y).abs() < 2);
    await tester.tapAt(icon);
    await tester.pumpAndSettle();
    expect(find.text('文件'), findsOneWidget);
    expect(button, findsOneWidget);
  });

  testWidgets('步骤摘要收起时一行，展开后显示全文', (tester) async {
    ToolItem tool(String id, ToolKind kind, String title, {Object? rawInput}) => ToolItem(
      id: id,
      turnId: 't',
      status: ItemStatus.completed,
      kind: kind,
      title: title,
      rawInput: rawInput,
      locations: const [],
      content: const [],
    );
    final title = '很长的工具标题' * 20;
    final timeline = Timeline(
      snapshot(0, [
        command('c', 'ls ' * 100),
        tool('r', ToolKind.read, 'Read'),
        tool('s', ToolKind.search, 'Grep'),
        tool('f', ToolKind.fetch, 'Fetch'),
        tool('o', ToolKind.other, title, rawInput: {'a': 1}),
      ]),
    );
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    addTearDown(tester.view.reset);
    await show(tester, timeline);
    bool cut(Finder text) => tester.renderObject<RenderParagraph>(text).didExceedMaxLines;

    final summary = find.textContaining('运行了 1 条命令');
    expect(cut(summary), isTrue);
    await tester.tap(summary);
    await tester.pumpAndSettle();
    expect(cut(summary), isFalse);

    expect(cut(find.text(title)), isTrue);
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    expect(cut(find.text(title)), isFalse);
  });

  testWidgets('不满一屏时从顶部排起，展开超出一屏时标题不动，新内容超出后开始跟随', (tester) async {
    final timeline = Timeline(
      snapshot(0, [
        user('u', '看看'),
        command('c1', 'ls', output: '文件\n' * 40),
        command('c2', 'pwd', output: '目录\n' * 40),
        agent('last', '开头'),
      ], running: 't'),
    );
    await show(tester, timeline);
    final top = tester.getTopLeft(find.text('看看'));
    expect(top.dy, lessThan(60));
    final header = tester.getTopLeft(find.text('运行了 2 条命令'));
    await tester.tap(find.text('运行了 2 条命令'));
    await tester.pump();
    await tester.tap(find.text('pwd'));
    await tester.pump();
    await tester.tap(find.text('ls'));
    await tester.pump();
    await tester.pump();
    expect(tester.getTopLeft(find.text('运行了 2 条命令')), header);
    expect(find.byTooltip('回到底部'), findsOneWidget);

    await tester.tap(find.text('运行了 2 条命令'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump();
    expect(tester.getTopLeft(find.text('看看')), top);
    await grow(tester, timeline, 1);
    expect(find.text('第 20 段').hitTestable(), findsOneWidget);
  });

  testWidgets('展开一组工具调用时标题留在原位，再点收起', (tester) async {
    final timeline = Timeline(
      snapshot(0, [
        for (var i = 0; i < 30; i++) user('u$i', '第 $i 条'),
        command('c1', 'ls', output: '很多文件'),
        command('c2', 'pwd', status: ItemStatus.failed),
        for (var i = 30; i < 34; i++) user('u$i', '第 $i 条'),
      ]),
    );
    await show(tester, timeline);
    final header = find.text('运行了 2 条命令');
    final before = tester.getTopLeft(header);
    expect(find.text('1 项失败'), findsOneWidget);
    expect(find.text('ls'), findsNothing);
    await tester.tap(header);
    await tester.pump();
    expect(tester.getTopLeft(header), before);

    final step = tester.getTopLeft(find.text('ls'));
    await tester.tap(find.text('ls'));
    await tester.pump();
    expect(tester.getTopLeft(find.text('ls').first), step);
    expect(find.text('很多文件'), findsOneWidget);

    await tester.tap(header);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('ls'), findsNothing);
    expect(find.text('第 33 条').hitTestable(), findsOneWidget);
    expect(find.byTooltip('回到底部'), findsNothing);
  });

  group('往前翻页', () {
    List<UserMessageItem> messages(int from, int to) => [
      for (var i = from; i < to; i++) user('u$i', '第 $i 条${'，内容' * (i % 40)}'),
    ];
    Timeline paged() =>
        Timeline(snapshot(0, [...messages(100, 150), agent('last', '开头')], running: 't', before: 'u100'));

    /// 画面里每条消息的位置。
    Map<String, Offset> positions(WidgetTester tester) => {
      for (final element in find.textContaining(RegExp('^第 .* 条')).hitTestable().evaluate())
        (element.widget as Text).data!: tester.getTopLeft(find.byWidget(element.widget)),
    };

    testWidgets('离开头不到一屏时才取，接上后正在看的内容不动', (tester) async {
      final timeline = paged();
      await show(tester, timeline);
      expect(loads, isEmpty);
      final list = find.bySubtype<CustomScrollView>();
      Future<void> up(bool Function() done) async {
        for (var i = 0; i < 200 && !done(); i++) {
          await tester.drag(list, const Offset(0, 200));
          await tester.pump();
        }
        expect(done(), isTrue);
      }

      await up(() => loads.isNotEmpty);
      for (final (page, before) in [(messages(50, 100), 'u50'), (messages(0, 50), null)]) {
        // 一直翻到顶端再接上，最容易看出跳动。
        await up(() => find.text('正在加载更早的内容…').hitTestable().evaluate().isNotEmpty);
        final seen = positions(tester);
        expect(seen, isNotEmpty);
        void expectStill() {
          final now = positions(tester);
          for (final MapEntry(:key, :value) in seen.entries) {
            expect(now[key]?.dy, closeTo(value.dy, 0.01), reason: key);
          }
        }

        rebuild(() => timeline.prepend(snapshot(0, page, before: before)));
        await tester.pump();
        expectStill();
        await grow(tester, timeline, before == null ? 100 : 1);
        expectStill();
      }
      await up(() => find.text('已到开头').hitTestable().evaluate().isNotEmpty);
    });

    testWidgets('滑动途中接上一页，照原来的速度继续', (tester) async {
      Future<double> fling({required bool insert}) async {
        final timeline = paged();
        await tester.pumpWidget(const SizedBox());
        await show(tester, timeline);
        await tester.fling(find.bySubtype<CustomScrollView>(), const Offset(0, 200), 1500);
        await tester.pump(const Duration(milliseconds: 100));
        if (insert) rebuild(() => timeline.prepend(snapshot(0, messages(50, 100), before: 'u50')));
        await tester.pump(const Duration(milliseconds: 100));
        return tester.getTopLeft(find.textContaining('第 140 条', skipOffstage: false)).dy;
      }

      expect(await fling(insert: true), closeTo(await fling(insert: false), 0.5));
    });

    testWidgets('加载中、失败可重试，切换时不移位', (tester) async {
      final timeline = Timeline(snapshot(0, messages(100, 103), before: 'u100'));
      await show(tester, timeline);
      // 不满一屏，打开就取。
      expect(loads, isNotEmpty);
      expect(loads, everyElement(isFalse));
      expect(find.text('正在加载更早的内容…'), findsOneWidget);
      final seen = positions(tester);
      rebuild(() => older = OlderPage.failed);
      await tester.pump();
      expect(find.text('更早的内容没有加载出来'), findsOneWidget);
      expect(positions(tester), seen);
      await tester.tap(find.text('重试'));
      expect(loads.last, isTrue);
      rebuild(() {
        older = OlderPage.idle;
        timeline.prepend(snapshot(0, messages(98, 100)));
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('已到开头'), findsOneWidget);
      expect(positions(tester), containsPair('第 100 条${'，内容' * 20}', seen['第 100 条${'，内容' * 20}']));
    });

    testWidgets('一次取全的会话不显示翻页的提示', (tester) async {
      await show(tester, streaming());
      await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 9000));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('已到开头'), findsNothing);
    });
  });

  // 子助手的行要从会话页取状态，在 subagent_test.dart 里测。
  testWidgets('协议里的全部条目类型都能显示', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 3000 * 3);
    addTearDown(tester.view.reset);
    const base = {'turnId': 't', 'status': 'completed'};
    const question = {...base, 'type': 'question', 'parentItemId': 'c', 'prompt': '选哪个？', 'multiSelect': false};
    final items = <Map<String, Object?>>[
      {...base, 'type': 'userMessage', 'text': '用户的话'},
      {...base, 'type': 'agentMessage', 'text': '**回复**正文'},
      {...base, 'type': 'reasoning', 'text': '先想一想'},
      {
        ...base,
        'type': 'tool',
        'kind': 'edit',
        'title': 'Edit',
        'rawInput': null,
        'locations': <Object?>[],
        'content': [
          {
            'type': 'diff',
            'path': '/a/b.dart',
            'hunks': [
              {'oldStart': 1, 'newStart': 1, 'oldText': '旧\n', 'newText': '新\n'},
            ],
            'additions': 1,
            'deletions': 1,
            'truncated': false,
          },
        ],
      },
      {
        ...base,
        'type': 'plan',
        'text': '标题\n\n说明',
        'steps': [
          {'text': '第一步', 'status': 'running'},
        ],
      },
      {...base, 'type': 'error', 'message': '出了问题', 'retryable': false},
      {...base, 'type': 'notice', 'text': '一条说明'},
      {...base, 'type': 'compaction'},
      {...base, 'type': 'handoff', 'fromRuntimeId': 'a', 'toRuntimeId': 'b', 'method': 'native', 'replayedTokens': 0},
      {...base, 'type': 'contextRefresh', 'trigger': 'manual', 'sections': <Object?>[], 'estimatedTokens': 1},
      {...base, 'type': 'pluginActivity', 'pluginId': 'git', 'phase': 'prepare'},
      {
        ...base,
        'type': 'topicProposal',
        'topics': [
          {'id': '1', 'title': '缓存', 'message': 'm', 'toDecide': 'd'},
        ],
      },
      {
        ...base,
        'type': 'topicResult',
        'topicSessionId': 'x',
        'mainSessionId': 's',
        'revision': 1,
        'conclusion': '用内存',
        'recordPath': '/r',
      },
      {
        ...base,
        'type': 'delegation',
        'task': '跑测试',
        'notification': 'after_turn',
        'delegation': {
          'type': 'Delegation',
          'id': 'd',
          'rootSessionId': 's',
          'parentSessionId': 's',
          'depth': 1,
          'deviceId': 'x',
          'runtimeId': 'r',
          'projectId': 'p',
          'state': 'running',
          'revision': 1,
        },
      },
      {
        ...base,
        'type': 'approval',
        'status': 'expired',
        'parentItemId': 'c',
        'prompt': '要运行命令吗？',
        'options': ['allowOnce', 'deny'],
      },
      {
        ...question,
        'status': 'answered',
        'options': [
          {'id': '1', 'label': '甲'},
        ],
        'allowFreeText': false,
        'secret': false,
        'answer': {
          'selected': ['1'],
          'text': '',
        },
      },
      {
        ...question,
        'status': 'answered',
        'options': <Object?>[],
        'allowFreeText': true,
        'secret': true,
        'answer': {'selected': <Object?>[], 'text': '不该出现'},
      },
    ];
    await show(
      tester,
      Timeline(
        snapshot(0, [
          for (final (index, item) in items.indexed) SessionItem.fromJson({...item, 'id': 'i$index'}),
        ]),
      ),
    );
    for (final text in [
      '用户的话', '回复正文', '出了问题', '一条说明', '上下文已压缩', '第一步', //
      '换了助手，对话从这里继续', '较早的对话已整理', '插件 git · 准备工作区 · 已完成', '提议的话题：缓存',
      '话题结论：用内存', '交办 · 进行中 · 跑测试', '已失效 · 要运行命令吗？', '甲', '回答不显示在记录里',
    ]) {
      expect(find.text(text, findRichText: true), findsWidgets, reason: text);
    }
    expect(find.textContaining('不该出现'), findsNothing);
    await tester.tap(find.text('编辑了 1 个文件'));
    await tester.pump();
    await tester.tap(find.text('b.dart'));
    await tester.pump();
    expect(find.textContaining('+ 新', findRichText: true), findsWidgets);
  });
}
