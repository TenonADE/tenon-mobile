import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/quota_bar.dart';
import 'package:tenon_mobile/ui/usage_sheet.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

/// 今天 [hour] 点。
int today(int hour, [int minute = 0]) =>
    DateUtils.dateOnly(DateTime.now()).add(Duration(hours: hour, minutes: minute)).millisecondsSinceEpoch;

const report = UsageUpdated(
  sessionId: 's',
  seq: 1,
  runId: 'r',
  inputTokens: 1,
  outputTokens: 1,
  contextUsedTokens: 50000,
  contextLimitTokens: 200000,
  costUsd: 1.456,
  cacheTtlSeconds: 300,
  lastRequestAt: 1,
  context: [
    ContextCategory(name: 'Messages', tokens: 42000),
    ContextCategory(name: 'Other', tokens: 800),
  ],
);

/// 上一轮两次，本轮一次，从新到旧。
final requests = [
  usageRecord(at: today(9, 3), input: 1000, read: 9000, output: 1084, took: 11900, first: 1900, model: 'opus'),
  usageRecord(at: today(9, 2), input: 500, output: 20, subagent: true, turnId: 'old'),
  usageRecord(at: today(9, 1), input: 2000, read: 2000, output: 300, took: 6000, first: 1000, turnId: 'old'),
];

void main() {
  Future<FakeDesk> open(
    WidgetTester tester, {
    UsageUpdated? usage = report,
    List<UsageRecord>? records,
    bool supported = true,
  }) async {
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    final quota = {
      'windows': [
        for (final (id, label, minutes, ratio) in [('h', 'codex · 5 hours', 300, 0.42), ('w', 'Weekly', 10080, 0.96)])
          {
            'id': id,
            'label': label,
            'durationMinutes': minutes,
            'usedRatio': ratio,
            'resetsAt': today(18),
            'source': 'response',
            'updatedAt': today(id == 'h' ? 9 : 8),
          },
      ],
    };
    desk
      ..usageHistory = supported
      ..requests = records ?? requests
      ..runtimes = [
        Runtime.fromJson({...runtime('r', harness: 'codex').toJson(), 'quota': quota}),
      ]
      ..sessions = [session('s', title: '主对话')]
      ..entities['s'] = [turn('t', ExecutionStatus.completed)]
      ..items['s'] = [agent('a', '开始')];
    if (usage != null) desk.usage['s'] = usage;
    desk.answer = (request) => switch (request.command) {
      GetSessionInjections() => Response(
        requestId: request.requestId,
        result: const SessionInjections(
          sessionId: 's',
          delegationToolsEnabled: true,
          estimated: true,
          items: [
            Injection(kind: 'mcpTool', source: 'tenon', name: 'delegate', estimatedTokens: 900),
            Injection(kind: 'mcpTool', source: 'tenon', name: 'list', estimatedTokens: 300),
            Injection(kind: 'instructions', source: 'tenon', name: 'guide', estimatedTokens: 80),
          ],
          totalEstimatedTokens: 1280,
        ),
      ),
      _ => null,
    };
    final computers = await tester.openChat([desk], find.text('开始'));
    await tester.waitFor(() => computers.all.single.runtimes.isNotEmpty);
    await tester.pump();
    await tester.tap(find.byWidgetPredicate((widget) => '${widget.runtimeType}' == '_UsageButton'));
    await tester.pump(const Duration(seconds: 1));
    if (supported) await tester.waitFor(() => computers.all.single.usageOf('s').records.isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    return desk;
  }

  Finder text(Pattern pattern) => find.descendant(
    of: find.byType(UsageSheet),
    matching: find.byWidgetPredicate(
      (widget) => widget is RichText && widget.text.toPlainText().replaceAll('\u00a0', ' ').contains(pattern),
      description: '$pattern',
    ),
  );

  /// 图里的各列，从旧到新。
  final columns = find.byWidgetPredicate(
    (widget) => widget is Semantics && (widget.properties.label?.contains(' · 输入 ') ?? false),
  );
  String selected(WidgetTester tester) =>
      tester.widgetList<Semantics>(columns).singleWhere((column) => column.properties.selected!).properties.label!;

  testWidgets('先给上下文和额度，再是合计和最近的请求，明细默认收起', (tester) async {
    tester.usePhone();
    await open(tester);
    expect(text('25%  50K / 200K'), findsOneWidget);
    expect(text('Codex 额度'), findsOneWidget);
    // 更新时间取各段里最早的。
    expect(text('更新于 08:00'), findsOneWidget);
    expect(text('codex · 5 小时'), findsOneWidget);
    expect(text('18:00 恢复'), findsNWidgets(2));
    String cell(String label) => tester
        .widget<Text>(
          find.byWidgetPredicate((widget) => widget is Text && (widget.semanticsLabel ?? '').startsWith(label)),
        )
        .data!;
    expect(
      [
        for (final name in ['输入', '输出', '缓存命中', 'token/秒']) cell('本轮 $name'),
      ],
      ['10K', '1.1K', '90%', '108'],
    );
    // 子 Agent 没有计时，也没有报告缓存。
    expect(
      [
        for (final name in ['输入', '输出', '缓存命中', 'token/秒']) cell('整个对话 $name'),
      ],
      ['14.5K', '1.4K', '79%', '92'],
    );
    expect(text(r'$1.46'), findsOneWidget);
    expect(text('约'), findsNothing);

    expect(text('对话消息'), findsNothing);
    await tester.tapOn(text('明细'));
    expect(text('对话消息'), findsOneWidget);
    expect(text('Other'), findsOneWidget);
    expect(text('已过期'), findsOneWidget);
    await tester.tapOn(text('Tenon 附加的内容'));
    await tester.waitFor(() => text('Tenon 的工具').evaluate().isNotEmpty);
    expect(text('1.2K'), findsOneWidget);
  });

  testWidgets('断线时没读到附加的内容，重连后自动读到', (tester) async {
    tester.usePhone();
    final desk = await open(tester);
    final restore = desk.cut();
    await tester.tapOn(text('明细'));
    await tester.tapOn(text('Tenon 附加的内容'));
    await tester.waitFor(() => text('没能读取').evaluate().isNotEmpty);
    restore();
    await tester.waitFor(() => text('Tenon 的工具').evaluate().isNotEmpty);
    expect(text('没能读取'), findsNothing);
  });

  testWidgets('点选或滑动逐次看，新请求到了仍停在选中的那次', (tester) async {
    tester.usePhone();
    final desk = await open(tester);
    expect(selected(tester), '09:03 · 108 token/秒 · 等首字 1.9 秒 · opus · 输入 10K（命中 90%） · 输出 1,084 · 共 11.9 秒');
    expect(text('108 token/秒 ·'), findsOneWidget);
    final height = tester.getSize(find.byType(UsageSheet)).height;

    await tester.tap(columns.at(1));
    await tester.pump();
    expect(selected(tester), '09:02 · 子 Agent · 输入 500 · 输出 20');
    expect(text('09:02 ·'), findsOneWidget);
    expect(tester.getSize(find.byType(UsageSheet)).height, height);
    await tester.drag(columns.at(1), const Offset(-40, 0));
    await tester.pump();
    expect(selected(tester), startsWith('09:01'));

    // 多到把它挤出最近 24 次时，图停在它那里。
    for (final (seq, count) in [(2, 1), (3, 30)]) {
      desk
        ..requests = [
          for (var minute = count; minute > 0; minute--) usageRecord(at: today(10, minute), input: 100, output: 1),
          ...requests,
        ]
        ..emit(UsageUpdated(sessionId: 's', seq: seq, runId: 'r', inputTokens: 1, outputTokens: 1, costUsd: seq));
      await tester.waitFor(() => text('\$$seq.00').evaluate().isNotEmpty);
      await tester.waitFor(() => columns.evaluate().length == (count == 1 ? 4 : 24));
      expect(selected(tester), startsWith('09:01'));
    }

    // 选回较新的，图也回到最新。
    await tester.tap(columns.last);
    await tester.pump();
    await tester.tap(columns.last);
    await tester.pump();
    expect(selected(tester), startsWith('10:30'));
  });

  testWidgets('旧版电脑只显示上下文和额度', (tester) async {
    tester.usePhone();
    final desk = await open(tester, supported: false);
    expect(text('25%  50K / 200K'), findsOneWidget);
    expect(find.descendant(of: find.byType(UsageSheet), matching: find.byType(QuotaBar)), findsNWidgets(3));
    for (final name in ['明细', 'token 用量', '费用', '最近的请求']) {
      expect(text(name), findsNothing);
    }
    expect(desk.commands.whereType<ListUsageRequests>(), isEmpty);
  });

  testWidgets('没有报告的数据不显示，也不写 0', (tester) async {
    tester.usePhone();
    await open(
      tester,
      usage: const UsageUpdated(sessionId: 's', seq: 1, runId: 'r', inputTokens: 1, outputTokens: 1),
      records: [usageRecord(at: today(9), input: 10)],
    );
    expect(text('/ '), findsNothing);
    for (final name in ['费用', '速度', 'token/秒', '输出', '缓存命中']) {
      expect(text(RegExp('^$name')), findsNothing);
    }
    expect(selected(tester), '09:00 · 输入 10');
  });

  for (final (name, size, scale) in [
    ('小屏手机', const Size(320, 568), 2.0),
    ('横屏手机', const Size(844, 390), 1.0),
    ('平板分栏', const Size(1180, 820), 1.3),
  ]) {
    for (final language in ['zh', 'en']) {
      testWidgets('$name $language 不溢出', (tester) async {
        tester.usePhone();
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        tester.platformDispatcher
          ..localesTestValue = [Locale(language)]
          ..textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester, records: [for (var i = 0; i < 30; i++) requests[i % 3]]);
        await tester.tapOn(text(language == 'zh' ? '明细' : 'Details'));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
