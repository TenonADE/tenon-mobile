import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/state/timeline.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'items.dart';

void main() {
  late StateSetter rebuild;

  Future<void> show(WidgetTester tester, Timeline timeline) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: tenonTheme(Brightness.light),
        locale: const Locale('zh'),
        localizationsDelegates: const [Strings.delegate, ...GlobalMaterialLocalizations.delegates],
        supportedLocales: Strings.supportedLocales,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              rebuild = setState;
              return TimelineView(timeline);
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
      {...base, 'type': 'subagent', 'childSessionId': 'x', 'task': '查资料'},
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
      '用户的话', '回复正文', '出了问题', '一条说明', '上下文已压缩', '第一步', '子助手 · 已完成 · 查资料', //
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
