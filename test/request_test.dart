import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/ui/request_rows.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'fake_link.dart';
import 'fake_webview.dart';
import 'items.dart';

const _base = {'turnId': 't', 'parentItemId': 'tool', 'status': 'pending'};

SessionItem _approval(String id, {Map<String, Object?> more = const {}}) => SessionItem.fromJson({
  ..._base,
  'type': 'approval',
  'id': id,
  'prompt': '要继续吗 $id',
  'options': ['allowOnce', 'deny'],
  ...more,
});

SessionItem _question(String id, {Map<String, Object?> more = const {}}) => SessionItem.fromJson({
  ..._base,
  'type': 'question',
  'id': id,
  'prompt': '选哪个？',
  'options': [
    {'id': '1', 'label': '甲', 'description': '第一个'},
    {'id': '2', 'label': '乙'},
  ],
  'multiSelect': false,
  'allowFreeText': false,
  'secret': false,
  ...more,
});

SessionItem _elicitation(Map<String, Object?> elicitation, {Map<String, Object?> more = const {}}) => _question(
  'q',
  more: {
    'options': [
      {'id': 'accept', 'label': 'Accept'},
      {'id': 'decline', 'label': 'Decline'},
    ],
    'elicitation': {'serverName': 'docs', ...elicitation},
    ...more,
  },
);

void main() {
  late List<FakeLink> links;
  late DaemonClient client;
  late Conversation conversation;
  late ValueNotifier<bool> online;

  FakeLink link() => links.last;

  List<Request> sent<C extends Command>() => [
    for (final link in links)
      for (final message in link.sent)
        if (message is Request && message.command is C) message,
  ];

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }

  /// 卡片刚出现或移位后要等一会儿才接受点击。
  Future<void> wait(WidgetTester tester) => tester.pump(const Duration(milliseconds: 320));

  Future<void> open(WidgetTester tester, List<SessionItem> items, {double height = 2400}) async {
    tester.view.physicalSize = Size(390 * 3, height * 3);
    addTearDown(tester.view.reset);
    links = [];
    online = ValueNotifier(false);
    client = DaemonClient(
      dial: directOnly(() async {
        links.add(FakeLink());
        return links.last;
      }),
      // 与 Computer 一致。
      onStatus: (status, _) {
        online.value = status == ConnectionStatus.open;
        if (online.value) conversation.confirm();
      },
      onRoutes: (_) {},
      onListChanged: (_) {},
      onActivities: (_) {},
      retryDelays: const [Duration.zero],
    );
    addTearDown(client.close);
    conversation = Conversation(client, 's');
    await tester.pumpWidget(
      MaterialApp(
        theme: themeOf(Brightness.light, TenonColors.light, const TenonSizes(TextStep.standard)),
        locale: const Locale('zh'),
        localizationsDelegates: const [Strings.delegate, ...GlobalMaterialLocalizations.delegates],
        supportedLocales: Strings.supportedLocales,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: Listenable.merge([online, conversation]),
            builder: (_, _) => RequestScope(
              conversation: conversation,
              online: online.value,
              live: conversation.live,
              where: '在 书房的 Mac 上执行',
              nameOf: (_) => null,
              child: switch (conversation.timeline) {
                null => const SizedBox(),
                final timeline => TimelineView(timeline, older: conversation.older, loadOlder: conversation.loadOlder),
              },
            ),
          ),
        ),
      ),
    );
    client.start();
    await settle(tester);
    link().receive(welcome);
    conversation.open();
    await settle(tester);
    link().reply<GetSnapshot>(snapshot(1, items, running: 't'));
    await settle(tester);
    link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 1));
    await settle(tester);
    await wait(tester);
  }

  Future<void> receive(WidgetTester tester, SessionEvent event) async {
    link().receive(StreamData(streamId: 'a', event: event));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await wait(tester);
    await tester.tap(find.text(text));
    await settle(tester);
  }

  /// 断线，重连由测试调用 [resume]。
  Future<void> drop(WidgetTester tester) async {
    link().drop();
    await settle(tester);
  }

  Future<void> resume(WidgetTester tester) async {
    link().receive(welcome);
    await settle(tester);
  }

  group('审批', () {
    testWidgets('处理完一条后，紧接着的点击不会落到下一条', (tester) async {
      await open(tester, [_approval('a'), _approval('b')]);
      await receive(tester, updated(2, _approval('a', more: {'status': 'expired'})));
      await tester.tap(find.text('本次允许'), warnIfMissed: false);
      await settle(tester);
      expect(sent<DecideApproval>(), isEmpty);
      await tap(tester, '本次允许');
      expect((sent<DecideApproval>().single.command as DecideApproval).approvalId, 'b');
    });

    testWidgets('刚出现和滚动后的卡片，停稳前点了不算', (tester) async {
      await open(tester, [for (var i = 0; i < 40; i++) user('u$i', '第 $i 条')], height: 700);
      Future<void> hit() async {
        await tester.tap(find.text('本次允许'), warnIfMissed: false);
        await settle(tester);
        expect(sent<DecideApproval>(), isEmpty);
      }

      await receive(tester, added(2, _approval('a')));
      await hit();
      await wait(tester);
      await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 40));
      await tester.pump();
      await hit();
      await tap(tester, '本次允许');
      expect(sent<DecideApproval>(), hasLength(1));
    });

    testWidgets('按下后、松手前换了内容，这一下作废', (tester) async {
      await open(tester, [command('tool', 'ls', status: ItemStatus.pending), _approval('a')]);
      final press = await tester.startGesture(tester.getCenter(find.text('本次允许')));
      await receive(tester, updated(2, command('tool', 'rm', status: ItemStatus.pending)));
      await wait(tester);
      await press.up();
      await settle(tester);
      expect(find.text('rm'), findsOneWidget);
      expect(sent<DecideApproval>(), isEmpty);
      await tap(tester, '本次允许');
      expect(sent<DecideApproval>(), hasLength(1));
    });
  });

  group('MCP 网址', () {
    const url = 'https://example.com/login?state=abc';
    late FakeBrowser browser;
    setUp(() => UrlLauncherPlatform.instance = browser = FakeBrowser());

    testWidgets('断线后核对成功也不自动打开，由用户再点', (tester) async {
      await open(tester, [
        _elicitation({'type': 'url', 'url': url}),
      ]);
      await tap(tester, '确认并打开');
      await drop(tester);
      await resume(tester);
      link().reply<AnswerQuestion>(const Ok());
      link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 1));
      await settle(tester);
      await receive(
        tester,
        updated(
          2,
          _elicitation(
            {'type': 'url', 'url': url},
            more: {
              'status': 'answered',
              'answer': {
                'selected': ['accept'],
                'text': '',
              },
            },
          ),
        ),
      );
      expect(browser.opened, isEmpty);
      expect(find.text('已回答：已确认前往 · example.com'), findsOneWidget);
      await tap(tester, '打开网址');
      expect(browser.opened, [url]);
    });
  });
}
