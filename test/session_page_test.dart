import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/item_rows.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

/// 一台带着会话 `s` 的电脑。
Future<FakeDesk> start(WidgetTester tester, {double height = 844, String name = '书房的 Mac'}) async {
  tester.usePhone();
  tester.view.physicalSize = Size(390 * 3, height * 3);
  final desk = (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start(name: name);
  }))!;
  return desk..sessions = [session('s', title: '主对话')];
}

/// 其他对话、插件或派出的任务发来的消息。
UserMessageItem _incoming(String id, String text, Map<String, Object?> origin) =>
    UserMessageItem.fromJson({...user(id, text).toJson(), 'origin': origin});

void main() {
  testWidgets('插件唤醒和话题交回单独成卡，插件唤醒的那一轮里的插话仍是我的消息', (tester) async {
    final desk = await start(tester);
    desk
      ..entities['s'] = [
        Turn.fromJson({
          ...turn('w', ExecutionStatus.completed).toJson(),
          'origin': {'kind': 'plugin', 'pluginId': 'lead'},
        }),
      ]
      ..items['s'] = [
        agent('a', '上一轮'),
        user('wake', '有任务做完了', turnId: 'w'),
        agent('b', '看一下结果', turnId: 'w'),
        user('steer', '先别急', turnId: 'w'),
        agent('c', '好', turnId: 'w'),
        _result('用第二个方案'),
        agent('d', '收到', turnId: 'x'),
      ];
    await tester.openChat([desk], find.text('收到'));
    final all = tester.cards();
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

  group('消息来源', () {
    testWidgets('写明来自哪个对话、插件或派出的任务，不画成我的消息，点开来源', (tester) async {
      final desk = await start(tester);
      desk
        ..coordinator = 'lead'
        ..pluginName = {'zh': '任务面板', 'en': 'Task board'}
        ..sessions.add(session('other', title: '登录重构'))
        ..items['s'] = [
          user('u', '我说的'),
          _incoming('a', '改用第二个方案', {'kind': 'session', 'sessionId': 'other'}),
          _incoming('b', 'Check the ledger', {'kind': 'plugin', 'pluginId': 'lead'}),
          _delegation(),
          _incoming('c', '要装依赖', {'kind': 'delegation', 'delegationId': 'd'}),
        ];
      await tester.openChat([desk], find.text('我说的'));
      expect(find.byType(Bubble), findsOneWidget);
      expect(find.text('来自插件 任务面板'), findsOneWidget);
      expect(find.text('“跑测试”请求批准'), findsOneWidget);
      expect(find.text('要装依赖'), findsOneWidget);

      await tester.tapOn(find.text('来自“登录重构”'));
      expect(find.byType(SessionPage), findsOneWidget);
      expect(find.text('登录重构'), findsOneWidget);
    });

    testWidgets('查不到名字时只写类别，不露出 ID', (tester) async {
      final desk = await start(tester);
      desk.items['s'] = [
        _incoming('a', '甲', {'kind': 'session', 'sessionId': 'secret-1'}),
        _incoming('b', '乙', {'kind': 'session', 'sessionId': 'secret-2', 'remote': true}),
        _incoming('c', '丙', {'kind': 'plugin', 'pluginId': 'secret-3'}),
        _incoming('d', '丁', {'kind': 'delegation', 'delegationId': 'secret-4'}),
      ];
      await tester.openChat([desk], find.text('甲'));
      for (final text in ['来自其他对话', '来自其他电脑上的对话', '来自插件', '派出的任务请求批准']) {
        expect(find.text(text), findsOneWidget);
      }
      expect(find.textContaining('secret'), findsNothing);
    });
  });

  testWidgets('协议里的全部条目类型都能显示', (tester) async {
    final desk = await start(tester, height: 3000);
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
    desk.items['s'] = [
      for (final (index, item) in items.indexed) SessionItem.fromJson({...item, 'id': 'i$index'}),
    ];
    await tester.openChat([desk], find.text('用户的话'));
    for (final text in [
      '用户的话', '回复正文', '出了问题', '一条说明', '上下文已压缩', '第一步', //
      '换了助手，对话从这里继续', '较早的对话已整理', '插件 · 准备工作区 · 已完成', '提议的话题：缓存',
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

DelegationItem _delegation({
  String state = 'running',
  Map<String, Object?> more = const {},
  Map<String, Object?> item = const {},
}) => DelegationItem.fromJson({
  'type': 'delegation',
  'id': 'work',
  'turnId': 't',
  'status': 'running',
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
    'state': state,
    'revision': 1,
    ...more,
  },
  ...item,
});

TopicResultItem _result(String conclusion) => TopicResultItem(
  id: 'r',
  status: 'completed',
  topicSessionId: 'topic',
  mainSessionId: 's',
  revision: 1,
  conclusion: conclusion,
  recordPath: '/topics/a',
);
