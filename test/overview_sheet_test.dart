import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/found_mark.dart';
import 'package:tenon_mobile/ui/overview_sheet.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

ToolItem edit(String id, String file, {int plus = 1}) => ToolItem(
  id: id,
  turnId: 't',
  status: ItemStatus.completed,
  kind: ToolKind.edit,
  title: 'edit',
  rawInput: null,
  locations: const [],
  content: [DiffContent(path: '/tenon/$file', hunks: const [], additions: plus, deletions: 1, truncated: false)],
);

DelegationItem delegated(String source, String target, String text) => DelegationItem(
  id: 'task-$target',
  turnId: 't',
  task: text,
  status: ItemStatus.running,
  notification: DelegationNotification.afterTurn,
  delegation: Delegation(
    id: 'd-$target',
    rootSessionId: source,
    parentSessionId: source,
    childSessionId: target,
    depth: 1,
    deviceId: 'host',
    runtimeId: 'r',
    projectId: 'p',
    state: DelegationState.running,
    revision: 1,
  ),
);

const child = SubagentItem(
  id: 'agent',
  turnId: 't',
  status: ItemStatus.completed,
  childSessionId: 'sub',
  task: '',
  result: '## 核对改动\n完成',
);

final sheet = find.byType(OverviewSheet);
Finder inside(String label) => find.descendant(of: sheet, matching: find.text(label, findRichText: true));

Future<FakeDesk> open(WidgetTester tester, List<SessionItem> items, {bool narrow = false, bool topics = false}) async {
  tester.usePhone();
  if (narrow) {
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  final desk = (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start();
  }))!;
  desk
    ..coordinator = 'lead'
    ..sessions = [
      if (topics) ...[
        domo('s', title: '负责人'),
        session('topic', title: '移动端', more: {'topicOf': 's'}),
        session(
          'review',
          title: '审查代码',
          more: {
            'delegatedFrom': {'sessionId': 'topic', 'delegationId': 'd-review'},
          },
        ),
      ] else
        session(
          's',
          title: '主对话',
          more: {
            'workspace': {'path': '/tenon', 'worktree': true, 'branch': 'feat/check'},
            'partner': {'id': 'a', 'name': 'Morgan'},
          },
        ),
      session('sub', parent: 's'),
      session('build', title: '构建'),
    ]
    ..runtimes = [
      Runtime.fromJson({
        ...runtime('r', harness: 'codex').toJson(),
        'quota': {
          'windows': [
            {
              'id': 'w',
              'label': 'Weekly',
              'durationMinutes': 10080,
              'usedRatio': 0.42,
              'source': 'response',
              'updatedAt': 1,
            },
          ],
        },
      }),
    ]
    ..usage['s'] = const UsageUpdated(
      sessionId: 's',
      seq: 1,
      runId: 'r',
      inputTokens: 1,
      outputTokens: 1,
      contextUsedTokens: 50,
      contextLimitTokens: 200,
    )
    ..entities['s'] = [turn('t', ExecutionStatus.completed)]
    ..items['s'] = [...items, agent('last', 'ready', status: ItemStatus.completed)]
    ..items['topic'] = [delegated('topic', 'review', '检查代码')]
    ..items['review'] = [user('u', 'topic result')]
    ..items['build'] = [user('u', 'build result')]
    ..items['sub'] = [agent('a', 'agent result', status: ItemStatus.completed)];
  final computers = await tester.openChat([desk], find.byType(TimelineView));
  await tester.waitFor(
    () =>
        desk.credited.contains('s') &&
        computers.all.single.conversation('s').live &&
        computers.all.single.runtimes.isNotEmpty,
  );
  await tester.tapOn(find.byTooltip(narrow ? 'More' : '更多'));
  await tester.tapOn(find.text(narrow ? 'Overview' : '概览'));
  await tester.pump();
  return desk;
}

void main() {
  testWidgets('信息与最近有步骤的计划，原位更新和断线保留', (tester) async {
    final desk = await open(tester, [
      plan('old', {'旧计划': ItemStatus.completed}),
      plan('p', {'读代码': ItemStatus.completed, '跑验证': ItemStatus.pending}),
      plan('empty', {}),
    ]);
    for (final label in [
      'tenon',
      'feat/check',
      '书房的 Mac',
      'Codex',
      'SMALL',
      'Morgan',
      '25%',
      '额度 · 每周',
      '42%',
      '计划 1/2',
      '读代码',
      '跑验证',
    ]) {
      expect(inside(label), findsOneWidget, reason: label);
    }
    expect(inside('旧计划'), findsNothing);
    expect(inside('任务'), findsNothing);
    desk.emit(updated(2, plan('p', {'读代码': ItemStatus.completed, '跑验证': ItemStatus.completed})));
    await tester.show(inside('计划 2/2'));
    desk.cut();
    await tester.waitOffline();
    await tester.show(inside('上次同步的状态'));
    expect(inside('计划 2/2'), findsOneWidget);
    expect(inside('42%'), findsOneWidget);
    await tester.tapOn(inside('读代码'));
    await tester.pump();
    expect(tester.widget<TimelineView>(find.byType(TimelineView)).stepId, 'p');
    expect(find.byType(FoundMark).hitTestable(), findsOneWidget);
  });

  testWidgets('重复路径合并计数，先列五个，Git 不可用时标出组里最后一次改动', (tester) async {
    await open(tester, [
      edit('first', 'a.dart', plus: 3),
      for (var i = 1; i <= 5; i++) edit('e$i', 'f$i.dart'),
      edit('latest', 'a.dart'),
      for (var i = 0; i < 18; i++) user('u$i', 'some text $i'),
    ]);
    expect(inside('6 个文件有改动'), findsOneWidget);
    expect(inside('a.dart'), findsOneWidget);
    expect(inside('+4 −2'), findsOneWidget);
    expect(inside('f5.dart'), findsNothing);
    await tester.ensureVisible(inside('再显示 1 个文件'));
    await tester.tapOn(inside('再显示 1 个文件'));
    expect(inside('f5.dart'), findsOneWidget);
    await tester.tapOn(inside('a.dart'));
    await tester.pump();
    expect(tester.widget<TimelineView>(find.byType(TimelineView)).stepId, 'latest');
    expect(find.byType(FoundMark).hitTestable(), findsOneWidget);
  });

  testWidgets('命令按状态分组倒序，完成后移到折叠区，展开跳回对应步骤', (tester) async {
    final desk = await open(tester, [
      command('ok', 'git status'),
      command('bad', 'npm test', status: ItemStatus.failed),
      command('run', 'npm run build', status: ItemStatus.running),
      command('wait', 'git push', status: ItemStatus.pending),
      approval('ap', tool: 'wait'),
      command('no', 'rm cache', status: ItemStatus.failed),
      approval('denied', tool: 'no', pending: false),
    ]);
    expect(inside('已拒绝'), findsOneWidget);
    expect(inside('失败'), findsOneWidget);
    expect(inside('git status'), findsNothing);
    expect(inside('等待批准'), findsOneWidget);
    expect(tester.getTopLeft(inside('git push')).dy, lessThan(tester.getTopLeft(inside('npm run build')).dy));
    expect(tester.getTopLeft(inside('npm run build')).dy, lessThan(tester.getTopLeft(inside('npm test')).dy));
    desk.emit(updated(2, command('run', 'npm run build')));
    await tester.show(inside('再显示 2 条命令'));
    expect(inside('npm run build'), findsNothing);
    await tester.ensureVisible(inside('再显示 2 条命令'));
    await tester.tapOn(inside('再显示 2 条命令'));
    await tester.ensureVisible(inside('npm run build'));
    await tester.tapOn(inside('npm run build'));
    await tester.pump();
    expect(tester.widget<TimelineView>(find.byType(TimelineView)).stepId, 'run');
    expect(
      find.descendant(of: find.byType(FoundMark), matching: find.textContaining('npm run build', findRichText: true)),
      findsOneWidget,
    );
  });

  for (final (label, id) in [('执行构建', 'build'), ('核对改动', 'sub'), ('检查代码', 'review'), ('来自话题「移动端」', 'topic')]) {
    testWidgets('从 Domo 概览打开 $label', (tester) async {
      await open(tester, [delegated('s', 'build', '执行构建'), child], topics: true);
      await tester.show(inside('检查代码'));
      expect(inside('审查代码'), findsNothing);
      expect(inside('来自话题「移动端」'), findsOneWidget);
      expect(inside('已完成'), findsOneWidget);
      await tester.ensureVisible(inside(label));
      await tester.tapOn(inside(label));
      await tester.pump();
      expect(tester.widget<SessionPage>(find.byType(SessionPage)).session.id, id);
    });
  }

  testWidgets('打开概览不追溯历史，每点一次只读一页', (tester) async {
    final desk = await open(tester, [
      command('old', 'git log', status: ItemStatus.failed),
      for (var i = 0; i < 50; i++) user('u$i', 'earlier $i'),
      plan('p', {'上一页': ItemStatus.completed}),
      for (var i = 0; i < 49; i++) user('v$i', 'recent $i'),
    ]);
    final pages = desk.commands.whereType<GetSnapshot>().where((c) => c.before != null);
    expect(pages, isEmpty);
    expect(inside('这里只统计已加载的内容。'), findsOneWidget);
    expect(inside('上一页'), findsNothing);
    await tester.tapOn(inside('加载更早的内容'));
    await tester.show(inside('上一页'));
    expect(pages.length, 1);
    expect(inside('git log'), findsNothing);
    await tester.tapOn(inside('加载更早的内容'));
    await tester.show(inside('git log'));
    expect(pages.length, 2);
    expect(inside('这里只统计已加载的内容。'), findsNothing);
  });

  testWidgets('英文小屏两倍字号能滚过所有段落', (tester) async {
    await open(tester, [
      plan('p', {'Review a long list of changes': ItemStatus.running}),
      edit('large', 'path/to/really_long_file_name_for_layout.dart', plus: 123456),
      delegated('s', 'build', 'Run automated checks on the latest release'),
      command('failed', 'flutter test --total-shards 2 --shard-index 1', status: ItemStatus.failed),
      command('ok', 'git log'),
    ], narrow: true);
    final scroll = find.descendant(of: sheet, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(inside('Show 1 more command'), 180, scrollable: scroll);
    await tester.tapOn(inside('Show 1 more command'));
    await tester.ensureVisible(inside('git log'));
    expect(tester.takeException(), isNull);
  });
}
