import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/timeline.dart';
import 'package:tenon_mobile/state/vault.dart';
import 'package:tenon_mobile/ui/changes_card.dart';
import 'package:tenon_mobile/ui/item_rows.dart';
import 'package:tenon_mobile/ui/reply_card.dart';
import 'package:tenon_mobile/ui/request_rows.dart';
import 'package:tenon_mobile/ui/step_rows.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_mobile/ui/tokens.gen.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';
import 'line_icons.dart';

void main() {
  late StateSetter rebuild;
  var older = OlderPage.idle;
  final loads = <bool>[];
  var live = true;
  var online = true;
  String? directory;
  late TenonColors grayColors;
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

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    grayColors = TenonColors.of((await Appearance.load(Vault()))..toolTone = ToolTone.gray, Brightness.light);
    directory = null;
    older = OlderPage.idle;
    live = true;
    online = true;
    loads.clear();
  });

  Future<void> show(
    WidgetTester tester,
    Timeline timeline, {
    TextStep size = TextStep.standard,
    TenonColors? colors,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: themeOf(Brightness.light, colors ?? TenonColors.light, TenonSizes(size)),
        locale: const Locale('zh'),
        localizationsDelegates: const [Strings.delegate, ...GlobalMaterialLocalizations.delegates],
        supportedLocales: Strings.supportedLocales,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              rebuild = setState;
              return RequestScope(
                conversation: conversation,
                online: online,
                live: live,
                where: '',
                nameOf: (_) => null,
                directory: directory,
                child: TimelineView(timeline, older: older, loadOlder: ({bool retry = false}) => loads.add(retry)),
              );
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

  testWidgets('自己的消息靠右，手机留出左边距，平板随对话宽度平滑过渡到七成', (tester) async {
    tester.usePhone();
    final timeline = Timeline(
      snapshot(0, [user('short', '好的'), user('long', '整理一下这次的改动，分别列出已完成的工作和还要确认的内容。' * 4), agent('answer', '已整理好。')]),
    );
    await show(tester, timeline);
    final bubbles = cardsIn(find.byType(Bubble));
    // 大字号时正文栏能宽到 840 以上，自己的消息才会占到七成。
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    for (final (screen, scale, width, limit) in [
      (390, 1.0, 370.0, 306.0),
      (619, 1.0, 599.0, 535.0),
      (620, 1.0, 600.0, 536.0),
      (740, 1.0, 720.0, 562.0),
      (1020, 1.0, 797.25, 578.74),
      (860, 1.3, 840.0, 588.0),
      (1020, 1.3, 1000.0, 700.0),
    ]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      tester.view.physicalSize = Size(screen * tester.view.devicePixelRatio, 2800);
      await tester.pumpAndSettle();
      final card = tester.getRect(find.byType(ReplyCard).first);
      final short = tester.getRect(bubbles.first);
      final long = tester.getRect(bubbles.last);
      final side = (screen - width) / 2;
      expect(card.left, closeTo(side, 0.1));
      expect(card.width, lessThan(width));
      expect(long.width, closeTo(limit, 0.1));
      expect(short.width, lessThan(long.width));
      expect(short.right, closeTo(screen - side, 0.1));
      expect(long.right, closeTo(screen - side, 0.1));
    }
  });

  testWidgets('按气泡宽度折行，短消息和刚好 12 行的没有按钮，长消息保留引用、附件、搭档和时间，复制全文', (tester) async {
    tester.usePhone();
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    final text = '${'文' * 260} @小林';
    final item = UserMessageItem.fromJson({
      ...user('u', text).toJson(),
      'startedAt': DateTime.now().copyWith(hour: 14, minute: 21).millisecondsSinceEpoch,
      'references': ['other'],
      'attachments': [const Attachment(id: 'a', name: '说明.txt', mimeType: 'text/plain', size: 5).toJson()],
      'partners': [const PartnerRef(id: 'p', name: '小林').toJson()],
    });
    await show(tester, Timeline(snapshot(0, [user('s', '好的'), user('n', '${'行\n' * 11}末行'), item])));
    await tester.pumpAndSettle();
    expect(find.text('展开全部'), findsOneWidget);
    expect(tester.widget<Text>(find.text(text)).maxLines, 8);
    for (final label in ['引用了 1 个对话', '说明.txt', '@小林', '14:21']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.byTooltip('复制').last);
    await tester.pump();
    expect(copied, text);
    await tester.tap(find.text('展开全部'));
    await tester.pumpAndSettle();
    expect(find.text('@小林').hitTestable(), findsOneWidget);
    final full = tester.widget<Text>(find.text(text));
    expect(full.maxLines, isNull);
    final mention = (full.textSpan! as TextSpan).children!.whereType<TextSpan>().singleWhere((s) => s.text == '@小林');
    expect(mention.style?.color, TenonColors.light.mineLink);
    expect(find.text('收起'), findsOneWidget);
  });

  testWidgets('长气泡滚走再回来仍展开，在正文底部收起后能看到这条消息', (tester) async {
    tester.usePhone();
    final text = List.filled(90, '长消息').join('\n');
    final timeline = Timeline(snapshot(0, [user('u', text), for (var i = 0; i < 30; i++) user('u$i', '后续消息 $i')]));
    await show(tester, timeline);
    final scroll = Scrollable.of(tester.element(find.text('后续消息 29'))).position;
    scroll.jumpTo(scroll.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开全部'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text(text)).height, greaterThan(1500));
    await tester.tap(find.byTooltip('回到底部'));
    await tester.pumpAndSettle();
    expect(find.text(text), findsNothing);
    await tester.scrollUntilVisible(find.text('收起'), -350, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text(text)).dy, lessThan(-1000));
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text(text).hitTestable(), findsOneWidget);
    expect(find.text('展开全部').hitTestable(), findsOneWidget);
  });

  testWidgets('自己的消息由上往下渐变、右下收小角，回复只在最后一段左下收小角', (tester) async {
    tester.usePhone();
    await show(
      tester,
      Timeline(snapshot(0, [user('u', '好的'), agent('a', '先看看'), command('c', 'ls'), agent('b', '做完了')])),
    );
    final mine = painterOf(cardsIn(find.byType(Bubble)).evaluate().single);
    const small = Radius.circular(RadiusTokens.radiusSm);
    const large = Radius.circular(RadiusTokens.radiusLg);
    expect(mine.radius, const BorderRadius.all(large).copyWith(bottomRight: small));
    expect((mine.top, mine.color), (LightTokens.surfaceMineTop, LightTokens.surfaceMine));
    final reply = cardsIn(find.byType(ReplyCard)).evaluate().map(painterOf).toList();
    expect(reply.length, greaterThan(1));
    for (final part in reply) {
      expect(part.radius, const BorderRadius.all(large).copyWith(bottomLeft: small));
    }
    expect([reply.where((part) => part.first).length, reply.where((part) => part.last).length], [1, 1]);
  });

  testWidgets('纯文字靠左随内容收窄，长文和带思考或工具的卡片用满整栏', (tester) async {
    tester.usePhone();
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio - 20;
    final cards = find.byType(ReplyCard);
    await show(
      tester,
      Timeline(
        snapshot(0, [
          agent('short', '整理好了。', turnId: 'a', status: ItemStatus.completed),
          agent('long', '把已完成的工作和还需要确认的事项分开列出。' * 4, turnId: 'b', status: ItemStatus.completed),
        ]),
      ),
    );
    final short = tester.getRect(cards.first);
    final long = tester.getRect(cards.last);
    expect(short.left, long.left);
    expect(short.width, lessThan(width / 2));
    expect(long.width, closeTo(width, 0.1));
    expect(tester.getTopLeft(find.byTooltip('复制').first).dx, short.left);

    for (final step in <SessionItem>[
      const ReasoningItem(id: 'r', turnId: 't', status: ItemStatus.completed, text: '想一想'),
      command('c', 'ls'),
    ]) {
      await show(
        tester,
        Timeline(
          snapshot(0, [
            agent('first', '检查中。', status: ItemStatus.completed),
            step,
            agent('last', '完成。', status: ItemStatus.completed),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(cards, findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        final rect = tester.getRect(cards.at(i));
        expect(rect.left, short.left);
        expect(rect.width, closeTo(width, 0.1));
      }
    }
  });

  testWidgets('连续的两条纯文字共用一张短卡，操作行仍只有一条', (tester) async {
    tester.usePhone();
    await show(
      tester,
      Timeline(
        snapshot(0, [
          agent('a', '整理好了。', status: ItemStatus.completed),
          agent('b', '还需要一份简报吗？', status: ItemStatus.completed),
        ]),
      ),
    );
    final card = find.byType(ReplyCard);
    expect(card, findsOneWidget);
    expect(tester.getSize(card).width, lessThan(370));
    expect(find.text('整理好了。'), findsOneWidget);
    expect(find.text('还需要一份简报吗？'), findsOneWidget);
    expect(find.byTooltip('复制'), findsOneWidget);
  });

  testWidgets('第二段文字还在输出时，加载动画在短卡下面，卡片宽度只跟随正文', (tester) async {
    tester.usePhone();
    final timeline = Timeline(
      snapshot(0, [agent('a', '先整理进度。', status: ItemStatus.completed), agent('b', '再写摘要。')], running: 't'),
    );
    await show(tester, timeline);
    final card = find.byType(ReplyCard);
    expect(card, findsOneWidget);
    expect(tester.getSize(card).width, lessThan(370));
    expect(tester.getTopLeft(find.byType(Spinner)).dy, greaterThanOrEqualTo(tester.getBottomLeft(card).dy));
    expect(find.byTooltip('复制'), findsNothing);
  });

  testWidgets('发送时间、复制和整轮耗时在卡片外，复制只取各自的正文', (tester) async {
    tester.usePhone();
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    final start = DateTime.now().copyWith(hour: 14, minute: 21, second: 55).millisecondsSinceEpoch;
    final timeline = Timeline(
      Snapshot(
        sessionId: 's',
        cursor: 1,
        entities: [
          Turn.fromJson({
            ...turn('t', ExecutionStatus.completed).toJson(),
            'startedAt': start,
            'endedAt': start + 8000,
          }),
        ],
        items: [
          UserMessageItem.fromJson({...user('u', '发给你').toJson(), 'startedAt': start}),
          agent('a1', '查一下', status: ItemStatus.completed),
          agent('a2', '**查好了**', status: ItemStatus.completed),
          command('c', 'ls'),
        ],
      ),
    );
    await show(tester, timeline);
    final copy = find.byTooltip('复制');
    expect(copy, findsNWidgets(2));
    expect(tester.getSize(copy.first), const Size.square(44));
    final userCard = cardsIn(find.byType(Bubble)).first;
    final card = find.byType(ReplyCard).last;
    expect(tester.getTopLeft(find.text('14:21')).dy, greaterThan(tester.getBottomLeft(userCard).dy));
    expect(tester.getTopLeft(find.text('14:22 · 用时 8 秒')).dy, greaterThan(tester.getBottomLeft(card).dy));
    final next = tester.getTopLeft(find.byType(ReplyCard).first).dy;
    expect(next - tester.getBottomLeft(userCard).dy, closeTo(32, 0.1));
    expect(tester.getBottomLeft(copy.first).dy, lessThanOrEqualTo(next));
    expect(tester.getSize(copy.last), const Size.square(44));
    expect(find.descendant(of: find.byType(ReplyCard), matching: copy), findsNothing);
    await tester.tap(copy.first);
    await tester.pump();
    await tester.tap(copy.last);
    await tester.pumpAndSettle();
    expect(copied, ['发给你', '**查好了**']);
  });

  testWidgets('用时满一小时只显示小时和分钟，保留具体结束时刻', (tester) async {
    final end = DateTime.now().copyWith(hour: 16, minute: 47, second: 0).millisecondsSinceEpoch;
    for (final (seconds, label) in [(3599, '59 分 59 秒'), (3600, '1 小时 0 分'), (7665, '2 小时 7 分')]) {
      final timeline = Timeline(
        Snapshot(
          sessionId: 's',
          cursor: 1,
          entities: [
            Turn.fromJson({
              ...turn('t', ExecutionStatus.completed).toJson(),
              'startedAt': end - seconds * 1000,
              'endedAt': end,
            }),
          ],
          items: [agent('a', '完成了', status: ItemStatus.completed)],
        ),
      );
      await show(tester, timeline);
      expect(find.text('16:47 · 用时 $label'), findsOneWidget);
    }
  });

  testWidgets('回复中显示整轮已用时间，完成后显示结束时刻和累计费用，历史轮不重复费用', (tester) async {
    tester.usePhone();
    final start = DateTime.now().millisecondsSinceEpoch - const Duration(hours: 2, minutes: 37).inMilliseconds;
    final end = DateTime.now().copyWith(hour: 16, minute: 47, second: 0).millisecondsSinceEpoch;
    final timeline = Timeline(
      Snapshot(
        sessionId: 's',
        cursor: 1,
        entities: [
          Turn.fromJson({...turn('old', ExecutionStatus.completed).toJson(), 'endedAt': end - 60000}),
          Turn.fromJson({...turn('t', ExecutionStatus.running).toJson(), 'startedAt': start}),
        ],
        items: [
          agent('a0', '上一条', turnId: 'old', status: ItemStatus.completed),
          agent('a1', '正在整理', status: ItemStatus.completed),
        ],
      ),
    );
    await show(tester, timeline);
    expect(find.text('16:46'), findsOneWidget);
    expect(find.text('2 小时 37 分 · 处理中'), findsOneWidget);
    expect(find.byType(Spinner), findsOneWidget);
    rebuild(() {
      timeline.apply(
        const UsageUpdated(sessionId: 's', seq: 2, runId: 'r', inputTokens: 10, outputTokens: 5, costUsd: 1.46),
      );
      timeline.apply(TurnEnded(sessionId: 's', seq: 3, turnId: 't', status: EndStatus.completed, endedAt: end));
    });
    await tester.pumpAndSettle();
    expect(find.byType(Spinner), findsNothing);
    expect(find.textContaining('16:47'), findsOneWidget);
    expect(find.text('16:46'), findsOneWidget);
    expect(find.textContaining(r'累计 $1.46'), findsOneWidget);
    rebuild(
      () => timeline.prepend(
        snapshot(0, [
          const ContextRefreshItem(
            id: 'context',
            status: ContextRefreshItemStatus.completed,
            trigger: ContextRefreshItemTrigger.manual,
            estimatedTokens: 1,
            sections: [],
          ),
        ]),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(r'整理后累计 $1.46'), findsOneWidget);
    // 估算量只在整理卡片上，费用行仍不重复显示。
    expect(find.text('约 1 token'), findsOneWidget);
    expect(find.textContaining('token'), findsOneWidget);
  });

  testWidgets('回复完成才显示复制，系统剪贴板拒绝时提示失败', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') throw PlatformException(code: 'denied');
      return null;
    });
    final timeline = Timeline(snapshot(0, [agent('a', '已处理', status: ItemStatus.completed)], running: 't'));
    await show(tester, timeline);
    expect(find.byTooltip('复制'), findsNothing);
    rebuild(() => timeline.apply(ended(1, 't')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('复制'));
    await tester.pumpAndSettle();
    expect(find.text('复制失败'), findsOneWidget);
    expect(find.text('已复制'), findsNothing);
  });

  testWidgets('正在回复和被截短的消息都不提供不完整的复制内容', (tester) async {
    final timeline = Timeline(snapshot(0, [user('u', '已截短'), agent('a', '正在回复')], running: 't', truncated: ['u']));
    await show(tester, timeline);
    expect(find.byTooltip('复制'), findsNothing);
  });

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
    expect(tester.cards(), [
      ['查一下', '查完了', '一条说明'],
      ['后台跑完了'],
    ]);

    // 新一轮刚开始，还没有内容。
    rebuild(() => timeline.apply(started(1, 't3')));
    await tester.pump();
    expect(find.byType(Spinner), findsOneWidget);
    expect(find.text('处理中'), findsOneWidget);
    rebuild(() => timeline.apply(added(2, agent('c1', '第三轮', turnId: 't3'))));
    await tester.pump();
    expect(tester.cards().last, ['第三轮']);
    expect(find.text('处理中'), findsOneWidget);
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

  for (final clipped in [false, true]) {
    testWidgets('工具输出有 1024 个字符时，${clipped ? '基础中继在两段之间标出省略位置' : '完整输出照原样显示'}', (tester) async {
      final head = '${'甲' * 511}🚀';
      final tail = '🌍${'乙' * 511}';
      final tool = ToolItem.fromJson({
        ...command('tool', 'npm test', output: '$head$tail').toJson(),
        if (clipped) 'outputTruncated': true,
      });
      await show(tester, Timeline(snapshot(0, [tool])));
      await tester.tap(find.text('运行 npm test'));
      await tester.pump();
      expect(find.text('仅显示输出的首尾各 512 个字符。'), clipped ? findsOneWidget : findsNothing);
      expect(find.text(clipped ? '$head\n…\n$tail' : '$head$tail'), findsOneWidget);
    });
  }

  group('状态如实', () {
    ToolItem tool({int? startedAt, ItemStatus status = ItemStatus.running, int? endedAt}) => ToolItem.fromJson({
      ...command('tool', 'npm test', status: status).toJson(),
      'startedAt': ?startedAt,
      'endedAt': ?endedAt,
    });
    ApprovalItem answered(int endedAt) => ApprovalItem.fromJson({
      ...approval('ap', pending: false).toJson(),
      'decision': 'allowOnce',
      'endedAt': endedAt,
    });

    testWidgets('命令等批准时只写等待批准，批准后才运行和计时，用时不算等待', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final timeline = Timeline(snapshot(0, [tool(startedAt: now - 60000), approval('ap')], running: 't'));
      await show(tester, timeline);
      expect(find.text('等待批准 npm test'), findsOneWidget);
      expect(find.byType(Spinner), findsNothing);
      expect(find.textContaining(RegExp(r'^\d+(s|m)')), findsNothing);

      rebuild(() => timeline.apply(updated(1, answered(now - 5000))));
      await tester.pump();
      expect(find.textContaining('等待批准'), findsNothing);
      expect(find.text('运行 npm test'), findsOneWidget);
      expect(find.byType(Spinner), findsNWidgets(2));
      expect(find.textContaining(RegExp(r'^[56]s$')), findsOneWidget);

      rebuild(
        () =>
            timeline.apply(updated(2, tool(startedAt: now - 60000, endedAt: now + 3000, status: ItemStatus.completed))),
      );
      await tester.pump();
      expect(find.text('8s'), findsOneWidget);
    });

    testWidgets('合并的步骤里，当前一步等批准时也这样写', (tester) async {
      await show(tester, Timeline(snapshot(0, [command('c', 'ls'), tool(), approval('ap')], running: 't')));
      expect(find.text('等待批准 npm test'), findsOneWidget);
      expect(find.byType(Spinner), findsNothing);
    });

    testWidgets('没追平时不转圈也不计时，写明是上次同步的，追平后恢复', (tester) async {
      final startedAt = DateTime.now().millisecondsSinceEpoch - 5000;
      live = false;
      await show(tester, Timeline(snapshot(0, [tool(startedAt: startedAt)], running: 't')));
      expect(find.text('上次同步时仍在进行，当前状态未知'), findsOneWidget);
      expect(find.byType(Spinner), findsNothing);
      expect(find.textContaining(RegExp(r'^\d+s$')), findsNothing);
      rebuild(() => live = true);
      await tester.pump();
      expect(find.text('处理中'), findsOneWidget);
      expect(find.byType(Spinner), findsNWidgets(2));
      expect(find.textContaining(RegExp(r'^\d+s$')), findsOneWidget);
    });

    testWidgets('后台状态不再显示在消息末尾', (tester) async {
      Session session(bool? background) => Session.fromJson({
        'type': 'Session',
        'id': 's',
        'projectId': 'p',
        'runtimeId': 'r',
        'kind': 'main',
        'readOnly': false,
        'canDelegate': true,
        'background': ?background,
        'config': {'permissionMode': 'auto', 'planMode': false},
      });
      final timeline = Timeline(snapshot(0, [agent('a', '先这样', status: ItemStatus.completed)], running: 't'))
        ..apply(SessionUpdated(sessionId: 's', seq: 1, session: session(true)));
      await show(tester, timeline);
      expect(find.text('后台还在运行'), findsNothing);
      rebuild(() => timeline.apply(ended(2, 't')));
      await tester.pump();
      expect(find.text('后台还在运行'), findsNothing);
      expect(find.byType(Spinner), findsNothing);
      rebuild(() => live = false);
      await tester.pump();
      expect(find.text('上次同步时后台还在运行，当前状态未知'), findsNothing);
      rebuild(() {
        live = true;
        timeline.apply(SessionUpdated(sessionId: 's', seq: 3, session: session(null)));
      });
      await tester.pump();
      expect(find.textContaining('后台'), findsNothing);
    });
  });

  group('自有工具', () {
    const uuid = '9c902824-bb6e-413c-a33c-46877848dd48';
    const ok = {'type': 'Ok'};
    Map<String, Object?> plugin(Object value) => {'type': 'PluginToolResult', 'text': jsonEncode(value)};

    Future<void> display(
      WidgetTester tester,
      String name,
      Object result, {
      Map<String, Object?> input = const {},
      String prefix = 'tenon / ',
      bool truncated = false,
      bool failed = false,
      bool output = false,
    }) async {
      final raw = result is String ? result : jsonEncode(result);
      final step = ToolItem(
        id: 'call',
        turnId: 't',
        status: failed ? ItemStatus.failed : ItemStatus.completed,
        kind: ToolKind.other,
        title: '$prefix$name',
        rawInput: input,
        locations: const [],
        content: [if (!output) MarkdownContent(text: raw)],
        output: output ? raw : null,
        outputTruncated: truncated,
      );
      await tester.pumpWidget(const SizedBox());
      await show(tester, Timeline(snapshot(0, [step])));
    }

    void noIds() => expect(find.textContaining(uuid, findRichText: true), findsNothing);
    void onlyTitle(WidgetTester tester, String title) {
      expect(find.text(title), findsOneWidget);
      final row = tester.widget<FoldRow>(find.byType(FoldRow));
      expect(row.id, isNull);
      expect(row.onTap, isNull);
      noIds();
    }

    testWidgets('记忆写入和更新看当时的正文，读取看返回，删除只有标题', (tester) async {
      for (final (op, label) in [('create', '写入记忆'), ('update', '更新记忆'), ('read', '查看记忆'), ('delete', '删除记忆')]) {
        final receipt = {'id': 'sidebar', if (op == 'read') 'content': '读到的正文' else 'op': op};
        await display(
          tester,
          'memory_item',
          plugin(receipt),
          input: {'op': op, 'id': 'sidebar', 'projectId': uuid, 'content': '侧边栏宽度 308 px。\n保留已有设置。'},
        );
        final title = '$label sidebar';
        if (op == 'delete') {
          onlyTitle(tester, title);
          continue;
        }
        expect(find.textContaining('侧边栏宽度'), findsNothing);
        await tester.tapOn(find.text(title));
        expect(find.text(op == 'read' ? '读到的正文' : '侧边栏宽度 308 px。\n保留已有设置。'), findsOneWidget);
        expect(find.textContaining('PluginToolResult'), findsNothing);
        noIds();
      }
    });

    testWidgets('搜索只显示匹配行，先看五条，剩余的可以展开和收起', (tester) async {
      final matches = [
        for (var i = 1; i <= 7; i++)
          {
            'id': 'note$i',
            'lines': ['匹配 $i', '第二行'],
            'extra': uuid,
          },
      ];
      await display(tester, 'memory_search', plugin(matches), input: {'keyword': '匹配'}, prefix: 'tenon__');
      await tester.tapOn(find.text('搜索记忆 “匹配” · 7 条'));
      expect(find.textContaining('匹配 5\n第二行'), findsOneWidget);
      expect(find.textContaining('note6'), findsNothing);
      final more = find.text('还有 2 条');
      expect(
        tester.getSize(find.ancestor(of: more, matching: find.byType(TextButton))).height,
        greaterThanOrEqualTo(44),
      );
      await tester.tapOn(more);
      expect(find.textContaining('note7'), findsOneWidget);
      noIds();
      await tester.tapOn(find.text('收起'));
      expect(find.textContaining('note7'), findsNothing);
    });

    testWidgets('空列表、空搜索和一句话没有展开入口', (tester) async {
      await display(tester, 'memory_search', [], input: {'keyword': '日志'});
      onlyTitle(tester, '搜索记忆 “日志” · 没有找到');
      await display(tester, 'list_sessions', {'sessions': []});
      onlyTitle(tester, '查看对话列表 没有内容');
      await display(tester, 'task', plugin({'versions': []}), input: {'op': 'list'});
      onlyTitle(tester, '查看任务 没有内容');
      await display(tester, 'approve', ok, input: {'approvalId': uuid, 'reason': '只读检查'});
      onlyTitle(tester, '批准任务的请求 只读检查');
      await display(
        tester,
        'ask_questions',
        ok,
        input: {
          'questions': [uuid],
        },
      );
      onlyTitle(tester, '向你提问');
      await display(
        tester,
        'read_session',
        {
          'items': [
            {'text': uuid},
          ],
        },
        input: {'sessionId': uuid},
      );
      onlyTitle(tester, '查看对话内容');
    });

    testWidgets('可用数排除只读和未安装，列出远端电脑、额度、搭档', (tester) async {
      await display(tester, 'list_runtimes', {
        'peers': [
          {'peerId': uuid, 'name': '工作电脑'},
        ],
        'targets': [
          {
            'peerId': uuid,
            'runtime': {
              'harness': 'codex',
              'models': ['a' * 32000],
              'quota': {
                'windows': [
                  {'label': '5h', 'usedRatio': 0.42},
                ],
              },
            },
          },
          {
            'peerId': uuid,
            'runtime': {'harness': 'pi', 'discoveryStatus': 'not-installed'},
          },
          {
            'peerId': uuid,
            'access': 'read-only',
            'runtime': {'harness': 'claude'},
          },
        ],
        'partners': [
          {'name': '代码审查', 'instructions': uuid},
        ],
      }, output: true);
      await tester.tapOn(find.text('查看可用的 Agent 1 个可用'));
      for (final part in ['Codex', '工作电脑 · 5h 已用 42%', '未安装', '只读', '代码审查', '搭档']) {
        expect(find.textContaining(part), findsOneWidget);
      }
      noIds();
    });

    testWidgets('任务、项目和委派列表只显示名称和状态', (tester) async {
      await display(
        tester,
        'task',
        plugin({
          'tasks': [
            {'title': '复核', 'taskId': uuid, 'closed': true},
          ],
        }),
        input: {'op': 'list'},
      );
      await tester.tapOn(find.text('查看任务 1 条'));
      expect(find.textContaining('已结束'), findsOneWidget);
      noIds();
      await display(tester, 'list_projects', [
        {'name': '演示', 'id': uuid, 'computer': '家里', 'unavailable': 'removed'},
      ]);
      await tester.tapOn(find.text('查看项目 1 条'));
      expect(find.textContaining('家里 · 已从那台电脑移除'), findsOneWidget);
      noIds();
      await display(tester, 'get_delegation_tree', {
        'delegations': [
          {'id': uuid, 'state': 'queued'},
        ],
      });
      await tester.tapOn(find.text('查看委派的任务 1 条'));
      expect(find.text('排队中'), findsOneWidget);
      noIds();
    });

    testWidgets('提交结果、话题和关闭任务仅显示对应段落', (tester) async {
      await display(
        tester,
        'submit_result',
        ok,
        input: {
          'summary': '结果正文',
          'outcome': 'partial',
          'openIssues': ['待复核'],
          'decision': '发布吗',
        },
      );
      await tester.tapOn(find.text('提交结果 只做完一部分'));
      for (final part in ['结果正文', '待复核', '需要你决定', '发布吗']) {
        expect(find.text(part), findsOneWidget);
      }
      await display(
        tester,
        'submit_topic',
        ok,
        input: {
          'conclusion': '选甲',
          'evidence': ['更快'],
          'files': ['a.dart', 'b.dart'],
        },
      );
      await tester.tapOn(find.text('交回结论'));
      for (final part in ['选甲', '依据', '更快', '文件', 'a.dart\nb.dart']) {
        expect(find.text(part), findsOneWidget);
      }
      await display(
        tester,
        'task',
        plugin({'title': '审查', 'request': '核对范围', 'decision': '确定版本', 'taskId': uuid}),
        input: {'op': 'close', 'taskId': uuid},
      );
      await tester.tapOn(find.text('结束任务 审查'));
      expect(find.text('核对范围'), findsOneWidget);
      expect(find.text('确定版本'), findsOneWidget);
      noIds();
    });

    testWidgets('失败只写错误消息，不显示原始回执和待发送的正文', (tester) async {
      for (final error in [
        {'type': 'CommandError', 'code': 'Denied'},
        {'code': 'ToolError'},
      ]) {
        await display(
          tester,
          'send_message',
          {...error, 'message': 'Permission denied $uuid'},
          failed: true,
          input: {'sessionId': uuid, 'text': '不应显示'},
        );
        await tester.tapOn(find.text('给对话发消息 没有发出'));
        expect(find.text('Permission denied'), findsOneWidget);
        expect(find.textContaining('code'), findsNothing);
        expect(find.textContaining('不应显示'), findsNothing);
        noIds();
      }
    });

    testWidgets('认不出的返回和未登记工具保留原文，自有工具隐藏输入，第三方 MCP 照旧', (tester) async {
      for (final (name, raw) in [
        ('list_sessions', 'bad JSON'),
        ('list_projects', '[{"name":"甲"},42]'),
        ('memory_list', '{"type":"PluginToolResult","text":"["}'),
        ('future_tool', '{"new":true}'),
        ('send_message', '未知回执'),
      ]) {
        await display(tester, name, raw, input: {'text': uuid});
        await tester.tapOn(find.byType(FoldRow));
        expect(find.text(raw), findsOneWidget);
        noIds();
      }
      await display(tester, 'memory_item', 'receipt', input: {'op': 'read', 'id': 'sidebar'}, prefix: 'other / ');
      await tester.tapOn(find.byType(FoldRow));
      expect(find.textContaining('"id": "sidebar"'), findsOneWidget);
      expect(find.text('receipt'), findsOneWidget);
    });

    testWidgets('截断时只保留可读的输入和标题，自己的 MCP 仍显示预览', (tester) async {
      const partial = '{"type":';
      for (final (name, title) in [('send_message', '给对话发消息'), ('session_reference', '回复引用的对话')]) {
        await display(tester, name, partial, truncated: true, input: {'sessionId': uuid, 'text': '先测'});
        await tester.tapOn(find.text(title));
        expect(find.text('先测'), findsOneWidget);
        expect(find.textContaining(partial), findsNothing);
        noIds();
      }
      await display(tester, 'list_runtimes', partial, truncated: true);
      onlyTitle(tester, '查看可用的 Agent');
      await display(tester, 'future_tool', partial, truncated: true);
      onlyTitle(tester, '调用 tenon / future_tool');
      await display(tester, 'send_message', partial, truncated: true, prefix: 'mcp__other__');
      await tester.tapOn(find.byType(FoldRow));
      expect(find.text(partial), findsOneWidget);
    });
  });

  testWidgets('Tenon 自己的工具写中文说法，不加动词；其他 MCP 工具照原名', (tester) async {
    ToolItem tool(String title, {Object? input, ItemStatus status = ItemStatus.completed}) => ToolItem(
      id: title,
      turnId: 't',
      status: status,
      kind: ToolKind.other,
      title: title,
      rawInput: input,
      locations: const [],
      content: const [],
    );
    for (final (item, label, named) in [
      (tool('mcp__tenon__delegate'), '委派任务', true),
      (tool('tenon / task', input: {'op': 'close'}), '结束任务', true),
      (tool('tenon__task', input: {'op': 'list'}), '查看任务', true),
      (tool('mcp__other__delegate'), 'mcp__other__delegate', false),
    ]) {
      await show(tester, Timeline(snapshot(0, [item])));
      expect(find.text(named ? label : '调用 $label'), findsOneWidget, reason: item.title);
      await tester.pumpWidget(const SizedBox());
    }

    // 几步合并时，摘要里正在做的那一步同样处理。
    final steps = [tool('mcp__other__delegate'), tool('mcp__tenon__delegate', status: ItemStatus.running)];
    await show(tester, Timeline(snapshot(0, steps, running: 't')));
    expect(find.text('委派任务', findRichText: true), findsOneWidget);

    // 都做完后，摘要写出前两种动作，其余只计数。
    await tester.pumpWidget(const SizedBox());
    final done = [
      for (final (at, name) in ['list_runtimes', 'delegate', 'delegate', 'list_sessions'].indexed)
        ToolItem.fromJson({...tool('mcp__tenon__$name').toJson(), 'id': '$at'}),
    ];
    await show(tester, Timeline(snapshot(0, done)));
    expect(find.text('查看可用的 Agent · 委派任务 2 次 · 调用了 1 次其他工具', findRichText: true), findsOneWidget);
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

    expect(cut(find.text('调用 $title')), isTrue);
    await tester.tap(find.text('调用 $title'));
    await tester.pumpAndSettle();
    expect(cut(find.text('调用 $title')), isFalse);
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
    await tester.tap(find.text('运行 pwd'));
    await tester.pump();
    await tester.tap(find.text('运行 ls'));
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

  ToolItem step(
    String id,
    ToolKind kind, {
    String title = 'x',
    Object? input,
    int? startedAt,
    int? endedAt,
    ItemStatus status = ItemStatus.completed,
    List<ToolContent> content = const [],
  }) => ToolItem(
    id: id,
    turnId: 't',
    status: status,
    kind: kind,
    title: title,
    rawInput: input,
    startedAt: startedAt,
    endedAt: endedAt,
    locations: const [],
    content: content,
  );
  DiffContent patch(String path, int added, {int removed = 0, String text = '新内容'}) => DiffContent(
    path: path,
    oldText: removed > 0 ? '旧内容' : '',
    newText: text,
    hunks: [],
    additions: added,
    deletions: removed,
    truncated: false,
  );

  testWidgets('每轮结果在结束后合并同路径的补丁，按行数取前三个，文件和列表独立展开', (tester) async {
    final timeline = Timeline(
      snapshot(0, [
        step('first', ToolKind.edit, content: [patch('/work/lib/a', 1), patch('b', 2), patch('c', 3), patch('d', 4)]),
        step('second', ToolKind.execute, content: [patch('/work/lib/a', 2, removed: 2, text: '第二次')]),
        step('bad', ToolKind.edit, status: ItemStatus.failed, content: [patch('bad', 99)]),
        agent('reply', '完成', status: ItemStatus.completed),
      ], running: 't'),
    );
    await show(tester, timeline);
    expect(find.byType(ChangesCard), findsNothing);
    rebuild(() => timeline.apply(ended(1, 't')));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('4 个文件有改动')).dy, greaterThan(tester.getBottomLeft(find.text('完成')).dy));
    expect(find.text('+12 −2'), findsOneWidget);
    expect(find.text('+3 −2'), findsOneWidget);
    expect(find.text('b'), findsNothing);
    final file = find.text('/work/lib/a');
    expect(tester.getTopLeft(file).dy, lessThan(tester.getTopLeft(find.text('d')).dy));
    expect(tester.getTopLeft(find.text('d')).dy, lessThan(tester.getTopLeft(find.text('c')).dy));
    final top = tester.getTopLeft(file);
    await tester.tapOn(file);
    expect(tester.getTopLeft(file), top);
    expect(find.byType(DiffView), findsNWidgets(2));
    expect(find.textContaining('+ 第二次'), findsOneWidget);
    final toggle = tester.getTopLeft(find.text('再显示 1 个文件'));
    await tester.tapOn(find.text('再显示 1 个文件'));
    expect(tester.getTopLeft(find.text('收起')).dy, closeTo(toggle.dy, 1));
    expect(find.text('b'), findsOneWidget);
    await tester.tapOn(find.text('收起'));
    expect(find.text('b'), findsNothing);
    expect(find.byType(DiffView), findsNWidgets(2));
  });

  testWidgets('过程摘要分开列编辑、删除和移动，两项以后写数量，失败和取消不算改动', (tester) async {
    final timeline = Timeline(
      snapshot(0, [
        step('a', ToolKind.edit, content: [patch('lib/a', 1), patch('lib/b', 2), patch('lib/c', 1)]),
        step('again', ToolKind.edit, content: [patch('lib/a', 1, removed: 2)]),
        step('b', ToolKind.delete, content: [patch('x', 0, removed: 3)]),
        step('c', ToolKind.move, content: [patch('y', 0)]),
        step('bad', ToolKind.edit, status: ItemStatus.failed, content: [patch('bad', 19)]),
        step('cancel', ToolKind.edit, status: ItemStatus.cancelled, content: [patch('cancel', 12)]),
      ], running: 't'),
    );
    await show(tester, timeline);
    expect(find.text('编辑了 a、b 及另外 1 个文件 +5 −2 · 删除了 x −3 · 移动了 y · 1 项失败'), findsOneWidget);
  });

  testWidgets('没有条目就失败仍显示一次原因，补到该轮条目后不重复', (tester) async {
    final timeline = Timeline(snapshot(0, [], running: 't'))
      ..apply(const TurnEnded(sessionId: 's', seq: 1, turnId: 't', status: EndStatus.failed, reason: '未能启动'));
    await show(tester, timeline);
    expect(find.textContaining('未能启动'), findsOneWidget);
    rebuild(() => timeline.apply(added(2, user('user', '开始'))));
    await tester.pump();
    expect(find.textContaining('未能启动'), findsOneWidget);
    expect(find.byType(TurnResultRow), findsOneWidget);
  });

  testWidgets('只交了提问卡的回答就失败的一轮，开始新的一轮后仍显示原因', (tester) async {
    const reply = UserMessageItem(
      id: 'reply',
      turnId: 't',
      status: 'completed',
      text: '回答',
      answersTo: AnswersTo(itemId: 'q'),
    );
    final timeline = Timeline(snapshot(0, [user('first', '开始', turnId: 'before'), reply], running: 't'))
      ..apply(const TurnEnded(sessionId: 's', seq: 1, turnId: 't', status: EndStatus.failed, reason: '额度用完'))
      ..apply(started(2, 'next'))
      ..apply(added(3, user('again', '再试', turnId: 'next')));
    await show(tester, timeline);
    final reason = find.textContaining('额度用完');
    expect(reason, findsOneWidget);
    expect(tester.getTopLeft(reason).dy, lessThan(tester.getTopLeft(find.text('再试')).dy));
  });

  testWidgets('翻页和新轮次保留各轮失败原因，额度写本地恢复时间，同一报错只显示一次', (tester) async {
    final timeline = Timeline(snapshot(0, [user('later', '再试')], running: 't', before: 'later'));
    final retry = DateTime(2035, 2, 3, 9, 5).millisecondsSinceEpoch;
    timeline.prepend(
      Snapshot(
        sessionId: 's',
        cursor: 0,
        entities: [
          Turn.fromJson({
            ...turn('old', ExecutionStatus.failed).toJson(),
            'error': {'kind': 'quota_exhausted', 'retryAt': retry},
            'reason': '额度不足',
          }),
        ],
        items: [
          user('old-user', '先试', turnId: 'old'),
          const ErrorItem(id: 'err', turnId: 'old', status: 'failed', message: '额度不足', retryable: true),
        ],
      ),
    );
    await show(tester, timeline);
    final quota = find.text('额度已用完，预计 2月3日 09:05 恢复\n额度不足');
    expect(quota, findsOneWidget);
    expect(find.textContaining('额度不足'), findsOneWidget);
    expect(tester.getTopLeft(quota).dy, lessThan(tester.getTopLeft(find.text('再试')).dy));
    rebuild(() {
      timeline.apply(
        const TurnEnded(
          sessionId: 's',
          seq: 1,
          turnId: 't',
          status: EndStatus.failed,
          error: TurnError(kind: TurnErrorKind.plugin),
          reason: '插件原文',
        ),
      );
      timeline.apply(started(2, 'next'));
      timeline.apply(added(3, user('new', '下一轮', turnId: 'next')));
    });
    await tester.pump();
    expect(quota, findsOneWidget);
    expect(find.textContaining('这一轮因插件出错中止了'), findsOneWidget);
    expect(find.text('插件原文'), findsNothing);
    await tester.tapOn(find.text('详情'));
    expect(find.text('插件原文'), findsOneWidget);
  });

  for (final (kind, key, value) in [
    (ToolKind.search, 'keyword', '查询词'),
    (ToolKind.fetch, 'url', 'https://example.org'),
  ]) {
    testWidgets('$kind 展开先看正文，普通连接不显示输入 JSON', (tester) async {
      await show(
        tester,
        Timeline(
          snapshot(0, [
            step(
              's',
              kind,
              input: {key: value, 'internal': '隐藏字段'},
              content: const [MarkdownContent(text: '可读结果')],
            ),
          ]),
        ),
      );
      await tester.tapOn(find.textContaining(value));
      expect(find.text('可读结果'), findsOneWidget);
      expect(find.textContaining('隐藏字段'), findsNothing);
    });
  }

  testWidgets('长改动只排版可见部分，滚动可看第 200 行之后直到末尾', (tester) async {
    final diff = patch('long.dart', 3000, text: List.generate(3000, (i) => '内容 ${i + 1}').join('\n'));
    await show(
      tester,
      Timeline(
        snapshot(0, [
          step('edit', ToolKind.edit, content: [diff]),
        ], running: 't'),
      ),
    );
    await tester.tapOn(find.text('编辑了 long.dart +3000'));
    final list = find.descendant(of: find.byType(DiffView), matching: find.byType(ListView));
    expect(list, findsOneWidget);
    expect(find.textContaining('+ 内容 1\n'), findsOneWidget);
    expect(find.textContaining('+ 内容 3000'), findsNothing);
    expect(find.text('改动太大，只显示一部分。'), findsNothing);
    final scroll = tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable)).first);
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    expect(find.textContaining('+ 内容 3000'), findsOneWidget);
    expect(find.textContaining('+ 内容 1\n'), findsNothing);
  });

  ReasoningItem thought(String id, String text, {int? startedAt, int? endedAt}) => ReasoningItem(
    id: id,
    turnId: 't',
    status: ItemStatus.completed,
    text: text,
    startedAt: startedAt,
    endedAt: endedAt,
  );
  List<ToolKind> chips(WidgetTester tester) => [
    for (final chip in tester.widgetList<ToolChip>(find.byType(ToolChip))) chip.kind,
  ];

  testWidgets('收起时左边的图标每种一次，按首次出现的顺序最多三个，思考不算', (tester) async {
    tester.usePhone();
    final steps = <SessionItem>[
      thought('r', '想'),
      step('a', ToolKind.search),
      step('b', ToolKind.execute),
      step('c', ToolKind.search),
      step('d', ToolKind.edit),
      step('e', ToolKind.read),
    ];
    await show(tester, Timeline(snapshot(0, steps)));
    expect(chips(tester), [ToolKind.search, ToolKind.execute, ToolKind.edit]);
    expect(find.textContaining(RegExp(r'^\+\d')), findsNothing);
    final icons = find.byType(ToolChip);
    expect(tester.getTopLeft(icons.first).dx, tester.getTopLeft(find.byType(ReplyCard)).dx + 13);
    expect(tester.getTopLeft(icons.at(1)).dx, lessThan(tester.getTopRight(icons.first).dx));

    await tester.pumpWidget(const SizedBox());
    await show(tester, Timeline(snapshot(0, [thought('r1', '想'), thought('r2', '再想')])));
    expect(chips(tester), [ToolKind.think]);
    expect(find.text('思考了一下'), findsOneWidget);
  });

  testWidgets('箭头紧跟文字，右边写这一段的总用时，不算等批准的时间，不到一秒不写', (tester) async {
    tester.usePhone();
    final waited = ApprovalItem.fromJson({
      ...approval('ap', tool: 'b', pending: false).toJson(),
      'decision': 'allowOnce',
      'endedAt': 52000,
    });
    final timeline = Timeline(
      snapshot(0, [
        thought('r', '想', startedAt: 1000, endedAt: 3000),
        step('a', ToolKind.search, startedAt: 5000, endedAt: 9000),
        step('b', ToolKind.search, startedAt: 12000, endedAt: 60000),
        waited,
      ]),
    );
    await show(tester, timeline);
    // 1 秒到 60 秒，中间等了 40 秒。
    final time = find.text('19s');
    expect(time, findsOneWidget);
    expect(tester.getTopRight(time).dx, closeTo(tester.getTopRight(find.byType(ReplyCard).first).dx - 13, 0.1));
    final text = tester.getRect(find.text('搜索了 2 次'));
    final caret = tester.getRect(findLine(LineIcons.caretRight));
    expect(caret.left - text.right, closeTo(6, 0.1));

    await tester.pumpWidget(const SizedBox());
    await show(
      tester,
      Timeline(
        snapshot(0, [
          step('a', ToolKind.search, startedAt: 1000, endedAt: 1200),
          step('b', ToolKind.search, startedAt: 1300, endedAt: 1900),
        ]),
      ),
    );
    expect(find.textContaining(RegExp(r'^\d+s$')), findsNothing);
  });

  testWidgets('进行中写整段的用时，等批准时不写，做完时数字接着走', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    ToolItem last(ItemStatus status, {int? endedAt}) =>
        step('b', ToolKind.execute, startedAt: now - 60000, endedAt: endedAt, status: status);
    // 先跑 20 秒，等批准 30 秒，批准后又跑了 30 秒。
    final timeline = Timeline(
      snapshot(0, [
        step('a', ToolKind.search, startedAt: now - 80000, endedAt: now - 60000),
        last(ItemStatus.running),
        approval('p', tool: 'b'),
      ], running: 't'),
    );
    final time = find.textContaining(RegExp(r'^\d+(s|m)'));
    await show(tester, timeline);
    expect(time, findsNothing);
    final allowed = ApprovalItem.fromJson({
      ...approval('p', tool: 'b', pending: false).toJson(),
      'decision': 'allowOnce',
      'endedAt': now - 30000,
    });
    rebuild(() => timeline.apply(updated(1, allowed)));
    await tester.pump();
    expect(find.textContaining(RegExp(r'^5[0-2]s$')), findsOneWidget);
    rebuild(() => timeline.apply(updated(2, last(ItemStatus.completed, endedAt: now + 3000))));
    await tester.pump();
    expect(find.text('53s'), findsOneWidget);
  });

  testWidgets('同时等批准的几步，等待时间只扣一次', (tester) async {
    ApprovalItem allowed(String id, String tool, int endedAt) => ApprovalItem.fromJson({
      ...approval(id, tool: tool, pending: false).toJson(),
      'decision': 'allowOnce',
      'endedAt': endedAt,
    });
    // 等到 41 秒和 51 秒，重叠的部分只算一次，60 秒里共等 50 秒。
    final steps = [
      step('a', ToolKind.search, startedAt: 1000, endedAt: 45000),
      step('b', ToolKind.search, startedAt: 2000, endedAt: 61000),
    ];
    await show(tester, Timeline(snapshot(0, [...steps, allowed('p', 'a', 41000), allowed('q', 'b', 51000)])));
    expect(find.text('10s'), findsOneWidget);
  });

  testWidgets('只有一步思考时直接写内容，只有标题不能点开，正文不露出记号也不重复标题', (tester) async {
    await show(tester, Timeline(snapshot(0, [thought('r', '**核对测试改动**')])));
    expect(find.text('思考 · 核对测试改动'), findsOneWidget);
    expect(findLine(LineIcons.caretRight), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await show(tester, Timeline(snapshot(0, [thought('r', '**核对测试改动**\n\n先看 **失败** 的用例。')])));
    await tester.tap(find.text('思考 · 核对测试改动'));
    await tester.pumpAndSettle();
    expect(find.text('先看 失败 的用例。', findRichText: true), findsOneWidget);
    expect(find.textContaining('核对测试改动', findRichText: true), findsOneWidget);
    // 点开直接是正文，不多列一行步骤。
    expect(find.byType(ToolChip), findsOneWidget);
    expect(find.textContaining('**', findRichText: true), findsNothing);
  });

  test('步骤详情里的路径按会话目录、工作树和远端主目录缩短', () {
    const root = '/Users/alice/dev/app';
    expect(displayPath('$root/lib/a.dart', root), 'lib/a.dart');
    const task = '$root-tasks/fix';
    expect(displayPath('$task/mobile/lib/a.dart', root), 'mobile/lib/a.dart');
    expect(displayPath('$task/mobile/lib/a.dart', '$task/root'), 'mobile/lib/a.dart');
    expect(displayPath('/Users/bob/dev/lib/a.dart', root, line: 7), '~/dev/lib/a.dart:7');
    expect(displayPath('/home/remote/a', root), '~/a');
    expect(displayPath('/var/lib/a', root), '/var/lib/a');
    expect(displayPath(r'C:\Users\sam\file.txt', root), '~/file.txt');
    expect(displayPath(r'C:\repo\lib\a.dart', 'c:/repo/'), 'lib/a.dart');
  });

  testWidgets('命令和输出合在一块，长命令先收起，复制得到去掉外壳的完整命令和输出', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    const script = 'set -e\nexport A=1\ncd app\nmake\nmake test';
    final tool = ToolItem.fromJson({
      ...command('c', "/opt/homebrew/bin/zsh -lc '$script'", output: '通过', cwd: '/work/app').toJson(),
      'exitCode': 2,
    });
    directory = '/work/app';
    await show(tester, Timeline(snapshot(0, [tool])));
    await tester.tap(find.text('运行 make'));
    await tester.pumpAndSettle();
    expect(find.text('通过'), findsOneWidget);
    expect(find.text('退出码 2'), findsOneWidget);
    expect(find.text('执行目录：/work/app'), findsNothing);
    expect(find.text(script), findsNothing);
    await tester.tap(find.text('完整命令 · 5 行'));
    await tester.pumpAndSettle();
    expect(find.text(script), findsOneWidget);
    expect(tester.getSize(find.byTooltip('复制')), const Size(44, 44));
    await tester.tap(find.byTooltip('复制'));
    await tester.pumpAndSettle();
    expect(copied, '$script\n\n通过');

    rebuild(() => directory = '/work');
    await tester.pump();
    expect(find.text('执行目录：app'), findsOneWidget);
  });

  testWidgets('有回答卡片的提问不再占一步，同一次 MCP 调用中途的提问不影响工具', (tester) async {
    QuestionItem question(String id, String tool, {Object? elicitation}) => QuestionItem.fromJson({
      'type': 'question',
      'id': id,
      'turnId': 't',
      'parentItemId': tool,
      'status': 'answered',
      'prompt': '可以单独修吗？',
      'options': <Object?>[],
      'multiSelect': false,
      'allowFreeText': true,
      'secret': false,
      'answer': {'selected': <Object?>[], 'text': '可以'},
      'elicitation': ?elicitation,
    });
    final timeline = Timeline(
      snapshot(0, [
        step('ask', ToolKind.other, title: 'request_user_input_async', input: const {'questions': <Object?>[]}),
      ], running: 't'),
    );
    await show(tester, timeline);
    expect(find.text('调用 request_user_input_async'), findsOneWidget);
    rebuild(() => timeline.apply(added(1, question('q', 'ask'))));
    await tester.pump();
    expect(find.textContaining('request_user_input_async'), findsNothing);
    expect(find.text('已回答：可以'), findsOneWidget);
    expect(find.text('可以单独修吗？'), findsNothing);
    await tester.tap(find.text('已回答：可以'));
    await tester.pump();
    expect(find.text('可以单独修吗？'), findsOneWidget);

    rebuild(() {
      timeline
        ..apply(added(2, step('mcp', ToolKind.other, title: 'crm / find')))
        ..apply(
          added(
            3,
            question(
              'q2',
              'mcp',
              elicitation: const {'type': 'url', 'serverName': 'crm', 'url': 'https://example.com'},
            ),
          ),
        );
    });
    await tester.pump();
    expect(find.text('调用 crm / find'), findsOneWidget);
  });

  testWidgets('图标设成灰色时收起和点开后一起变，失败的一步仍是红色', (tester) async {
    final light = TenonColors.light;
    final steps = [step('a', ToolKind.search), step('b', ToolKind.execute, status: ItemStatus.failed)];
    List<(Color?, Color?)> tones() => [
      for (final chip in find.byType(ToolChip).evaluate())
        (
          (tester
                      .widget<Container>(
                        find.descendant(of: find.byWidget(chip.widget), matching: find.byType(Container)),
                      )
                      .decoration!
                  as BoxDecoration)
              .color,
          tester
              .widget<LineIcon>(find.descendant(of: find.byWidget(chip.widget), matching: find.byType(LineIcon)))
              .color,
        ),
    ];
    final gray = (light.field, light.textSecondary);
    const failed = (ToolTokens.fail, Colors.white);
    await show(tester, Timeline(snapshot(0, steps)));
    expect(tones(), [(ToolTokens.search, Colors.white), (ToolTokens.exec, Colors.white)]);
    await tester.pumpWidget(const SizedBox());
    await show(tester, Timeline(snapshot(0, steps)), colors: grayColors);
    expect(tones(), [gray, gray]);
    await tester.tap(find.textContaining('搜索了 1 次'));
    await tester.pumpAndSettle();
    expect(tones(), [gray, gray, gray, failed]);
  });

  testWidgets('窄屏大字时，运行中的长命令、失败数和用时都可见', (tester) async {
    tester.usePhone();
    tester.view.physicalSize = Size(320, 840) * tester.view.devicePixelRatio;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final now = DateTime.now().millisecondsSinceEpoch;
    final timeline = Timeline(
      snapshot(0, [
        ToolItem.fromJson({...command('a', 'status', status: ItemStatus.failed).toJson(), 'startedAt': now - 754000}),
        for (var i = 0; i < 3; i++) command('b$i', 'ls'),
        ToolItem.fromJson({
          ...command('c', 'git log --oneline --all', status: ItemStatus.running).toJson(),
          'startedAt': now - 5000,
        }),
      ], running: 't'),
    );
    await show(tester, timeline);
    expect(tester.takeException(), isNull);
    expect(find.text('1 项失败'), findsOneWidget);
    expect(tester.getTopRight(find.textContaining('12m')).dx, lessThan(310));
    expect(tester.getSize(find.textContaining('git log')).width, greaterThan(60));
  });

  for (final scale in [1.3, 3.0]) {
    testWidgets('320 宽、大字号再放大 $scale 倍，收起和全部点开都不溢出', (tester) async {
      tester.usePhone();
      tester.view.physicalSize = Size(320, 6000) * tester.view.devicePixelRatio;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const diff = DiffContent(
        path: 'lib/widgets/reminder_menu.dart',
        oldText: '旧',
        newText: '新',
        hunks: [],
        additions: 1234,
        deletions: 567,
        truncated: false,
      );
      final steps = <SessionItem>[
        thought('r', '**${'很长的标题' * 6}**\n\n正文', startedAt: 0, endedAt: 5000),
        step('m', ToolKind.switchMode, startedAt: 5000, endedAt: 4000000, status: ItemStatus.failed),
        step('e', ToolKind.edit, startedAt: 5000, endedAt: 4000000, status: ItemStatus.failed, content: const [diff]),
        ToolItem.fromJson({
          ...command('c', 'a\nb\nc\nd\ne', output: '输出' * 40, status: ItemStatus.failed).toJson(),
          'startedAt': 5000,
          'endedAt': 8000000,
        }),
      ];
      await show(tester, Timeline(snapshot(0, steps)), size: TextStep.large);
      expect(tester.takeException(), isNull);
      await tester.tap(find.textContaining('项失败'));
      await tester.pumpAndSettle();
      for (final text in ['思考 很长', 'reminder_menu', '运行 a', '完整命令']) {
        await tester.tap(find.textContaining(text).first);
        await tester.pumpAndSettle();
      }
      expect(find.byType(DiffView), findsOneWidget);
      expect(find.text('a\nb\nc\nd\ne'), findsOneWidget);
      expect(tester.takeException(), isNull);
      for (final caret in findLine(LineIcons.caretDown).evaluate()) {
        expect(tester.getTopRight(find.byWidget(caret.widget)).dx, lessThan(310));
      }
    });
  }

  for (final (size, height) in [(TextStep.small, 28), (TextStep.standard, 30), (TextStep.large, 34)]) {
    testWidgets('展开步骤按桌面行高排列，整行可点，摘要保留点击高度 $height', (tester) async {
      tester.usePhone();
      final timeline = Timeline(snapshot(0, [for (var i = 0; i < 5; i++) command('c$i', 'cmd$i', output: '输出$i')]));
      await show(tester, timeline, size: size);
      final header = find.text('运行了 5 条命令');
      final card = find.byType(ReplyCard);
      final collapsed = tester.getSize(card).height;
      expect(collapsed, greaterThanOrEqualTo(44));
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(tester.getSize(card).height - collapsed, closeTo(5 * height, 0.1));
      final y = tester.getCenter(find.text('运行 cmd0')).dy;
      for (var i = 1; i < 5; i++) {
        expect(tester.getCenter(find.text('运行 cmd$i')).dy - y, closeTo(i * height, 0.1));
      }
      await tester.tapAt(Offset(tester.getTopRight(card).dx - 20, y + 2 * height));
      await tester.pumpAndSettle();
      expect(find.text('输出2'), findsOneWidget);
      expect(find.text('输出1'), findsNothing);
      expect(find.text('输出3'), findsNothing);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(tester.getSize(card).height, collapsed);
    });
  }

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
    final header = find.text('运行了 2 条命令 · 1 项失败');
    final before = tester.getTopLeft(header);
    expect(tester.widget<Text>(header).style!.color, TenonColors.light.textSecondary);
    expect(find.text('运行 ls'), findsNothing);
    await tester.tap(header);
    await tester.pump();
    expect(tester.getTopLeft(header), before);

    final step = tester.getTopLeft(find.text('运行 ls'));
    await tester.tap(find.text('运行 ls'));
    await tester.pump();
    expect(tester.getTopLeft(find.text('运行 ls')), step);
    expect(find.text('很多文件'), findsOneWidget);

    await tester.tap(header);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('运行 ls'), findsNothing);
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
      for (final element in find.textContaining(RegExp('^第 .* 条')).evaluate())
        if ((Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio).contains(
          tester.getCenter(find.byWidget(element.widget)),
        ))
          (element.widget as Text).textSpan!.toPlainText(): tester.getTopLeft(find.byWidget(element.widget)),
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
      Future<Map<String, Offset>> fling({required bool insert}) async {
        final timeline = paged();
        await tester.pumpWidget(const SizedBox());
        await show(tester, timeline);
        await tester.fling(find.bySubtype<CustomScrollView>(), const Offset(0, 200), 1500);
        await tester.pump(const Duration(milliseconds: 100));
        if (insert) rebuild(() => timeline.prepend(snapshot(0, messages(50, 100), before: 'u50')));
        await tester.pump(const Duration(milliseconds: 100));
        return positions(tester);
      }

      final baseline = await fling(insert: false);
      final inserted = await fling(insert: true);
      expect(baseline, isNotEmpty);
      expect(inserted.keys, unorderedEquals(baseline.keys));
      for (final MapEntry(:key, :value) in baseline.entries) {
        expect(inserted[key]?.dy, closeTo(value.dy, 0.5), reason: key);
      }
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
      rebuild(() {
        older = OlderPage.loading;
        online = false;
      });
      await tester.pump();
      expect(find.text('连上后继续加载更早的内容'), findsOneWidget);
      expect(find.byType(Spinner), findsNothing);
      expect(positions(tester), seen);
      rebuild(() {
        older = OlderPage.failed;
        online = true;
      });
      await tester.pump();
      await tester.tap(find.text('重试'));
      expect(loads.last, isTrue);
      rebuild(() {
        older = OlderPage.idle;
        timeline.prepend(snapshot(0, messages(98, 100)));
      });
      await tester.pump();
      await tester.pump();
      expect(positions(tester), containsPair('第 100 条${'，内容' * 20}', seen['第 100 条${'，内容' * 20}']));
      // 消息下有独立操作行，接上的两条消息可能已经在屏幕上方。
      await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(find.text('已到开头').hitTestable(), findsOneWidget);
    });

    testWidgets('一次取全的会话不显示翻页的提示', (tester) async {
      await show(tester, streaming());
      await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 9000));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('已到开头'), findsNothing);
    });
  });

  // 子 Agent 的行要从会话页取状态，在 subagent_test.dart 里测。
}
