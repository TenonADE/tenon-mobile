import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/identity.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/batch_draft.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/ui/request_rows.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/timeline_view.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'fake_link.dart';
import 'items.dart';
import 'line_icons.dart';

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

SessionItem _delegation({
  Map<String, Object?> more = const {},
  String state = 'queued',
  String? decision,
  Map<String, Object?>? partner,
}) => SessionItem.fromJson({
  'type': 'delegation',
  'id': 'd-item',
  'turnId': 't',
  'status': 'pending',
  'task': '跑完整测试\n再汇总结果',
  'notification': 'none',
  'delegation': {
    'type': 'Delegation',
    'id': 'd',
    'rootSessionId': 's',
    'parentSessionId': 's',
    'depth': 1,
    'deviceId': 'mini',
    'runtimeId': 'r',
    'projectId': 'p',
    'state': state,
    'revision': 0,
    'partner': ?partner,
    'permissionRequest': {'harness': 'pi', 'parentMode': 'auto', 'requestedMode': 'full-access', 'decision': ?decision},
  },
  ...more,
});

class _Browser extends UrlLauncherPlatform {
  final opened = <String>[];

  @override
  Null get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return true;
  }
}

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

  Future<void> open(
    WidgetTester tester,
    List<SessionItem> items, {
    double height = 2400,
    String? running = 't',
    Welcome host = welcome,
    Snapshot? first,
  }) async {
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
    link().receive(host);
    conversation.open();
    await settle(tester);
    link().reply<GetSnapshot>(first ?? snapshot(1, items, running: running));
    await settle(tester);
    link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 1));
    await settle(tester);
    await wait(tester);
  }

  Future<void> receive(WidgetTester tester, SessionEvent event) async {
    link().receive(StreamData(streamId: 'a', event: event));
    await settle(tester);
  }

  Future<void> fail<C extends Command>(WidgetTester tester, String code) async {
    link().receive(
      Error(
        requestId: link().request<C>().requestId,
        error: CommandError(code: code, message: '原因'),
      ),
    );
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

  Future<void> resume(WidgetTester tester, [Welcome host = welcome]) async {
    link().receive(host);
    await settle(tester);
  }

  bool enabled(WidgetTester tester, String label) =>
      tester.widget<ActionButton>(find.widgetWithText(ActionButton, label, skipOffstage: false)).onPressed != null;

  QuestionAnswer answer() => (sent<AnswerQuestion>().last.command as AnswerQuestion).answer;

  group('审批', () {
    testWidgets('只显示给出的选项，读文件时显示路径，写明授权范围和执行位置', (tester) async {
      final read = ToolItem.fromJson(const {
        'type': 'tool',
        'id': 'tool',
        'turnId': 't',
        'status': 'pending',
        'kind': 'read',
        'title': 'Read',
        'rawInput': null,
        'locations': [
          {'path': '/etc/hosts', 'line': 3},
          {'path': '/home/other/docs/a.md', 'line': 5},
        ],
        'content': <Object?>[],
      });
      await open(tester, [
        read,
        _approval(
          'a',
          more: {
            'options': ['deny', 'allowAlways', 'allowOnce'],
            'grant': {
              'decision': 'allowAlways',
              'scope': 'project',
              'rules': [
                {'type': 'commandPrefix', 'value': 'git push'},
                {'type': 'host', 'value': 'example.com'},
              ],
              'directories': ['/data'],
            },
          },
        ),
      ]);
      expect(find.text('/etc/hosts:3'), findsOneWidget);
      expect(find.text('~/docs/a.md:5'), findsOneWidget);
      expect(tester.widgetList<ActionButton>(find.byType(ActionButton)).map((button) => button.label), [
        '本次允许',
        '总是允许',
        '拒绝',
      ]);
      expect(find.text('选“总是允许”后不再询问：以“git push”开头的命令、访问 example.com、访问文件夹 /data。\n对这个项目的所有对话有效。'), findsOneWidget);
      expect(find.text('在 书房的 Mac 上执行'), findsOneWidget);
    });

    testWidgets('完整显示很长的命令', (tester) async {
      final text = [for (var i = 0; i < 1500; i++) 'echo $i'].join('\n');
      await open(tester, [command('tool', text, status: ItemStatus.pending), _approval('a')], height: 60000);
      expect(find.text(text), findsOneWidget);
    });

    testWidgets('执行目录缩写主目录后仍可换行看全，电脑没给就不写', (tester) async {
      const cwd = '/Users/demo/Developer/tenon/worktrees/feat-m4-mobile/packages/a-very-long-package-name';
      await open(tester, [
        command('tool', 'git push', status: ItemStatus.pending, cwd: cwd),
        _approval('a'),
        command('other', 'git pull', status: ItemStatus.pending),
        _approval('b', more: {'parentItemId': 'other'}),
      ]);
      final directory = find.text('执行目录：~/Developer/tenon/worktrees/feat-m4-mobile/packages/a-very-long-package-name');
      expect(tester.renderObject<RenderParagraph>(directory).didExceedMaxLines, isFalse);
      expect(find.textContaining('执行目录'), findsOneWidget);
    });

    testWidgets('审批已显示后，工具条目补上的命令和目录也显示出来', (tester) async {
      final approval = _approval('a');
      await open(tester, [command('tool', '', status: ItemStatus.pending), approval]);
      await receive(tester, updated(2, command('tool', 'rm -rf build', status: ItemStatus.pending, cwd: '/repo')));
      expect(find.descendant(of: find.byType(RequestCard), matching: find.text('rm -rf build')), findsOneWidget);
      expect(find.text('执行目录：/repo'), findsOneWidget);
    });

    testWidgets('工具条目晚于审批到达，之后再更新，都显示最新内容', (tester) async {
      await open(tester, [_approval('a')]);
      await receive(tester, added(2, command('tool', 'ls', status: ItemStatus.pending)));
      final card = find.byType(RequestCard);
      expect(find.descendant(of: card, matching: find.text('ls')), findsOneWidget);
      await receive(tester, updated(3, command('tool', 'rm -rf build', status: ItemStatus.pending, cwd: '/repo')));
      expect(find.descendant(of: card, matching: find.text('rm -rf build')), findsOneWidget);
      expect(find.text('执行目录：/repo'), findsOneWidget);
    });

    testWidgets('改动只显示了一部分时，允许按钮上方再提示一次，仍可允许', (tester) async {
      final diff = {
        'type': 'diff',
        'path': '/work/a.dart',
        'oldText': '',
        'newText': '新的一行',
        'hunks': <Object>[],
        'additions': 900,
        'deletions': 0,
      };
      await open(tester, [
        _approval(
          'a',
          more: {
            'diffs': [
              {...diff, 'truncated': true},
              {...diff, 'path': '/work/b.dart', 'truncated': false},
            ],
          },
        ),
      ]);
      final note = find.text('改动太大，只显示一部分。');
      expect(note, findsNWidgets(2));
      // 后一份在所有改动下面、按钮上面。
      final last = tester.getTopLeft(note.last).dy;
      expect(last, greaterThan(tester.getTopLeft(find.textContaining('b.dart')).dy));
      expect(last, lessThan(tester.getTopLeft(find.text('本次允许')).dy));
      await tap(tester, '本次允许');
      expect((sent<DecideApproval>().single.command as DecideApproval).decision, ApprovalDecision.allowOnce);
    });

    testWidgets('连点只提交一次，结果到达前不能再点', (tester) async {
      await open(tester, [_approval('a')]);
      await tester.tap(find.text('本次允许'));
      await tester.tap(find.text('拒绝'));
      await settle(tester);
      final command = sent<DecideApproval>().single.command as DecideApproval;
      expect((command.approvalId, command.decision), ('a', ApprovalDecision.allowOnce));
      expect(find.text('正在提交…'), findsOneWidget);
      link().reply<DecideApproval>(const Ok());
      await settle(tester);
      expect(enabled(tester, '拒绝'), isFalse);
      await receive(
        tester,
        updated(
          2,
          _approval(
            'a',
            more: {
              'status': 'answered',
              'decision': 'allowOnce',
              'decidedBy': 'user',
              'answeredOn': {'name': Identity.name},
            },
          ),
        ),
      );
      expect(find.text('已允许（本次） · 要继续吗 a'), findsOneWidget);
      expect(find.byType(ActionButton), findsNothing);
    });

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

    testWidgets('审批滚出画面时提示有几件，点提示回到它，处理后提示消失', (tester) async {
      await open(tester, [
        _approval('a'),
        for (var i = 0; i < 30; i++) user('u$i', '第 $i 条'),
        _question('q'),
      ], height: 700);
      final tip = find.ancestor(of: find.textContaining('件需要你'), matching: find.bySubtype<FilledButton>());
      await tester.pumpAndSettle();
      expect(find.text('选哪个？').hitTestable(), findsOneWidget);
      expect(find.text('1 件需要你'), findsOneWidget);
      await tester.tap(tip);
      await tester.pumpAndSettle();
      expect(find.text('要继续吗 a').hitTestable(), findsOneWidget);
      // 现在看不到的是另一件。
      expect(find.descendant(of: tip, matching: findLine(LineIcons.caretDown)), findsOneWidget);
      await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(find.text('2 件需要你'), findsOneWidget);
      await receive(tester, updated(2, _approval('a', more: {'status': 'expired'})));
      await receive(tester, updated(3, _question('q', more: {'status': 'expired'})));
      expect(tip, findsNothing);
    });

    testWidgets('提交时断线，重连后用同一个请求 ID 核对', (tester) async {
      await open(tester, [_approval('a')]);
      await tap(tester, '本次允许');
      await drop(tester);
      expect(find.textContaining('连上后会自动核对'), findsOneWidget);
      expect(enabled(tester, '拒绝'), isFalse);
      await resume(tester);
      final [first, second] = sent<DecideApproval>();
      expect(second.requestId, first.requestId);
      expect(second.command.toJson(), first.command.toJson());
      link().reply<DecideApproval>(const Ok());
      await settle(tester);
      await drop(tester);
      await resume(tester);
      expect(sent<DecideApproval>(), hasLength(2));
    });

    testWidgets('断线期间已被处理，核对时不报错也不影响下一条', (tester) async {
      await open(tester, [_approval('a'), _approval('b')]);
      await tester.tap(find.text('本次允许').first);
      await settle(tester);
      await drop(tester);
      await resume(tester);
      await fail<DecideApproval>(tester, 'NotPending');
      expect(find.textContaining('没有提交成功'), findsNothing);
      link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 1));
      await settle(tester);
      await receive(
        tester,
        updated(
          2,
          _approval(
            'a',
            more: {
              'status': 'answered',
              'decision': 'deny',
              'decidedBy': 'user',
              'answeredOn': {'deviceId': 'x', 'name': '书房的 Mac'},
            },
          ),
        ),
      );
      expect(find.text('已在 书房的 Mac 上拒绝 · 要继续吗 a'), findsOneWidget);
      expect(find.byType(ActionButton), findsNWidgets(2));
      expect({for (final item in sent<DecideApproval>()) (item.command as DecideApproval).approvalId}, {'a'});
    });

    testWidgets('没连上时不能点，已失效时写明原因', (tester) async {
      await open(tester, [
        _approval('a'),
        _approval('old', more: {'status': 'expired'}),
      ]);
      expect(find.textContaining('不用再处理'), findsOneWidget);
      await drop(tester);
      expect(enabled(tester, '本次允许'), isFalse);
      expect(find.text('连上电脑后才能提交。'), findsOneWidget);
      // 正在重连，停下它的计时。
      client.close();
      await settle(tester);
    });

    testWidgets('提交失败时说明原因，可以再试', (tester) async {
      await open(tester, [_approval('a')]);
      await tap(tester, '本次允许');
      await fail<DecideApproval>(tester, 'InternalError');
      expect(find.text('没有提交成功：InternalError: 原因'), findsOneWidget);
      expect(enabled(tester, '本次允许'), isTrue);
    });
  });

  group('更早的内容里等处理的', () {
    const hint = '来自更早的内容，还在等你处理';
    final recent = [for (var i = 0; i < 30; i++) user('u$i', '第 $i 条')];

    testWidgets('审批显示在末尾并写明来自更早的内容，翻到它那一页也不移走，允许后收起', (tester) async {
      final tool = command('tool', 'git push', status: ItemStatus.pending, cwd: '/repo');
      await open(
        tester,
        const [],
        height: 800,
        first: snapshot(1, recent, running: 't', before: 'u0', outside: [tool, approval('a')]),
      );
      expect(find.text(hint).hitTestable(), findsOneWidget);
      expect(find.text('git push').hitTestable(), findsOneWidget);
      expect(find.text('执行目录：/repo'), findsOneWidget);
      final card = tester.getTopLeft(find.byType(RequestCard));
      conversation.loadOlder();
      await settle(tester);
      link().reply<GetSnapshot>(snapshot(1, [tool, approval('a')]));
      await settle(tester);
      expect(tester.getTopLeft(find.byType(RequestCard)), card);
      await tap(tester, '本次允许');
      expect((sent<DecideApproval>().single.command as DecideApproval).approvalId, 'a');
      await receive(tester, updated(2, approval('a', pending: false)));
      expect(find.text(hint), findsNothing);
      expect(find.byType(RequestCard), findsNothing);
    });

    testWidgets('提问和提问卡都能作答', (tester) async {
      await open(
        tester,
        const [],
        first: snapshot(1, [user('u', '最近')], before: 'u', outside: [_question('q'), batch('b')]),
      );
      expect(find.text(hint), findsNWidgets(2));
      await tap(tester, '甲');
      await tap(tester, '提交回答');
      expect(answer().selected, ['1']);
      await tap(tester, '全部按推荐');
      expect((sent<SendTurn>().single.command as SendTurn).answers!.itemId, 'b');
    });
  });

  group('内容被截短的审批', () {
    const allows = ['本次允许', '本对话允许', '总是允许'];
    const warning = '内容不全，请到电脑上查看完整内容';
    final tool = command('tool', '… && rm -rf build', status: ItemStatus.pending);
    final full = command('tool', 'git push && rm -rf build', status: ItemStatus.pending);

    void expectAllowed(WidgetTester tester, bool allowed) {
      expect(find.text(warning), allowed ? findsNothing : findsOneWidget);
      expect([for (final label in allows) enabled(tester, label)], everyElement(allowed));
      expect(enabled(tester, '拒绝'), isTrue);
    }

    for (final outside in [false, true]) {
      testWidgets('${outside ? '窗口外' : '窗口里'}的只能拒绝，两条都收到完整内容后才能允许', (tester) async {
        final items = [tool, approval('a')];
        await open(
          tester,
          const [],
          first: outside
              ? snapshot(1, [user('u', '最近')], running: 't', before: 'u', outside: items, truncated: ['tool', 'a'])
              : snapshot(1, items, running: 't', truncated: ['tool', 'a']),
        );
        expectAllowed(tester, false);
        await tester.tap(find.text('本次允许'));
        await settle(tester);
        expect(sent<DecideApproval>(), isEmpty);
        await receive(tester, updated(2, full));
        expectAllowed(tester, false);
        await receive(tester, updated(3, approval('a')));
        expectAllowed(tester, true);
      });
    }

    testWidgets('基础中继省略了审批材料时不能允许，恢复完整材料后才能允许', (tester) async {
      final omitted = ApprovalItem.fromJson({...approval('a').toJson(), 'detailsOmitted': true});
      await open(tester, [full, omitted]);
      expectAllowed(tester, false);
      await tester.tap(find.text('本次允许'));
      await settle(tester);
      expect(sent<DecideApproval>(), isEmpty);
      await receive(tester, updated(2, approval('a')));
      expectAllowed(tester, true);
    });

    testWidgets('只有工具被截短时也不能允许，拒绝照常提交', (tester) async {
      await open(
        tester,
        const [],
        first: snapshot(1, [tool, approval('a')], running: 't', truncated: ['tool']),
      );
      expectAllowed(tester, false);
      await tap(tester, '拒绝');
      expect((sent<DecideApproval>().single.command as DecideApproval).decision, ApprovalDecision.deny);
    });
  });

  testWidgets('用户拒绝的操作写“已拒绝”，不算失败', (tester) async {
    await open(tester, [
      command('tool', 'git push', status: ItemStatus.failed),
      _approval('a', more: {'status': 'answered', 'decision': 'deny'}),
    ]);
    final label = tester.widget<Text>(find.text('已拒绝'));
    expect(label.style!.color, isNot(TenonColors.light.error));
    expect(find.text('失败'), findsNothing);
  });

  testWidgets('允许后执行失败的仍写“失败”，合并的步骤只数真正失败的', (tester) async {
    await open(tester, [
      command('tool', 'git push', status: ItemStatus.failed),
      command('other', 'git pull', status: ItemStatus.failed),
      _approval('a', more: {'status': 'answered', 'decision': 'deny'}),
      _approval('b', more: {'parentItemId': 'other', 'status': 'answered', 'decision': 'allowOnce'}),
    ]);
    await tap(tester, '运行了 2 条命令 · 1 项失败');
    expect(find.text('已拒绝'), findsOneWidget);
    expect(find.text('失败'), findsOneWidget);
  });

  group('提问', () {
    testWidgets('回答交上去后等确认，送达不明时留下写过的内容，密文不显示', (tester) async {
      Map<String, Object?> submitted(String text) => {
        'allowFreeText': true,
        'submission': {
          'answer': {
            'selected': ['2'],
            'text': text,
          },
        },
      };
      await open(tester, [_question('q', more: submitted('先看成本'))]);
      expect(find.text('已提交，等待 Agent 确认 · 选哪个？'), findsOneWidget);
      expect(find.text('提交'), findsNothing);

      await receive(tester, updated(2, _question('q', more: {...submitted('先看成本'), 'status': 'expired'})));
      expect(find.text('答案送达未确认，请核对后再发送 · 选哪个？'), findsOneWidget);
      expect(find.widgetWithText(SelectableText, '乙\n先看成本'), findsOneWidget);

      await receive(
        tester,
        updated(3, _question('q', more: {...submitted('暗号'), 'status': 'expired', 'secret': true})),
      );
      expect(find.textContaining('暗号'), findsNothing);
    });

    testWidgets('单选改选后只提交最后选的', (tester) async {
      await open(tester, [_question('q')]);
      expect(enabled(tester, '提交回答'), isFalse);
      await tap(tester, '甲');
      await tap(tester, '乙');
      await tap(tester, '提交回答');
      expect(answer().toJson(), {
        'selected': ['2'],
        'text': '',
      });
    });

    testWidgets('多选加自由输入，断线和滚动不丢已填内容', (tester) async {
      final question = _question('q', more: {'multiSelect': true, 'allowFreeText': true});
      await open(tester, [for (var i = 0; i < 40; i++) user('u$i', '第 $i 条'), question], height: 700);
      await tap(tester, '甲');
      await tap(tester, '乙');
      await tester.enterText(find.byType(TextField), ' 还有丙 ');
      await drop(tester);
      expect(enabled(tester, '提交回答（已选 2 项）'), isFalse);
      await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 2000));
      await tester.pumpAndSettle();
      await resume(tester);
      await tester.tap(find.byTooltip('回到底部'));
      await settle(tester);
      expect(find.text(' 还有丙 '), findsOneWidget);
      await tap(tester, '提交回答（已选 2 项）');
      expect(answer().toJson(), {
        'selected': ['1', '2'],
        'text': '还有丙',
      });
    });

    testWidgets('输入时列表移位，输入框不失去焦点', (tester) async {
      final question = _question('q', more: {'allowFreeText': true});
      await open(tester, [for (var i = 0; i < 40; i++) user('u$i', '第 $i 条'), question], height: 700);
      await tester.showKeyboard(find.byType(TextField));
      await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 60));
      await settle(tester);
      expect(find.byTooltip('回到底部'), findsOneWidget);
      expect(tester.testTextInput.hasAnyClients, isTrue);
    });

    testWidgets('为露出输入框而自动滚动时，停在该停的位置', (tester) async {
      final question = _question('q', more: {'allowFreeText': true});
      await open(tester, [for (var i = 0; i < 40; i++) user('u$i', '第 $i 条'), question], height: 700);
      final field = find.byType(TextField);
      final before = tester.getTopLeft(field).dy;
      tester
          .renderObject(field)
          .showOnScreen(rect: Rect.fromLTWH(0, -before - 100, 100, 700), duration: const Duration(milliseconds: 100));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.getTopLeft(field).dy, closeTo(before + 100, 1));
      expect(find.byTooltip('回到底部'), findsOneWidget);
    });

    testWidgets('回答超过一帧时说明太长，保留内容，改短后可以再交', (tester) async {
      await open(tester, [
        _question('q', more: {'allowFreeText': true}),
      ]);
      final text = '长' * (400 * 1024);
      final reply = conversation.replyTo('q')..update(() => conversation.replyTo('q').text = text);
      await conversation.respond(
        'q',
        AnswerQuestion(
          sessionId: 's',
          questionId: 'q',
          answer: QuestionAnswer(selected: const [], text: text),
        ),
      );
      await settle(tester);
      expect(reply.busy, isFalse);
      expect(reply.text, text);
      expect(find.text('没有提交成功：内容太长，请缩短后再试'), findsOneWidget);
    });

    testWidgets('密文遮住显示、原样提交，回答后不留在界面上', (tester) async {
      final question = {'options': <Object?>[], 'allowFreeText': true, 'secret': true};
      await open(tester, [_question('q', more: question)]);
      await tester.enterText(find.byType(TextField), ' 口令 ');
      await settle(tester);
      expect(tester.widget<TextField>(find.byType(TextField)).obscureText, isTrue);
      final reply = conversation.replyTo('q');
      await tap(tester, '提交回答');
      expect(answer().text, ' 口令 ');
      link().reply<AnswerQuestion>(const Ok());
      await settle(tester);
      expect(reply.text, isEmpty);
      await receive(tester, updated(2, _question('q', more: {...question, 'status': 'answered'})));
      expect(find.text('已回答：回答不显示在记录里'), findsOneWidget);
      expect(find.textContaining('口令'), findsNothing);
      expect(conversation.replyTo('q').text, isEmpty);
    });

    testWidgets('别的设备先回答时直接变成已回答', (tester) async {
      await open(tester, [_question('q')]);
      await tap(tester, '甲');
      await receive(
        tester,
        updated(
          2,
          _question(
            'q',
            more: {
              'status': 'answered',
              'answer': {
                'selected': ['2'],
                'text': '',
              },
              'answeredOn': {'name': '书房的 Mac'},
            },
          ),
        ),
      );
      expect(find.text('选哪个？'), findsNothing);
      await tap(tester, '已在 书房的 Mac 上回答：乙');
      expect(find.text('选哪个？'), findsOneWidget);
      expect(find.byType(ActionButton), findsNothing);
    });

    testWidgets('MCP 表单的各类字段都校验，改对后才提交', (tester) async {
      await open(tester, [
        _elicitation({
          'type': 'form',
          'fields': {
            'name': {'kind': 'string', 'label': '名称', 'required': true, 'minLength': 2, 'maxLength': 4},
            'port': {'kind': 'integer', 'label': '端口', 'minimum': 1, 'maximum': 10},
            'ratio': {'kind': 'number', 'label': '比例'},
            'force': {'kind': 'boolean', 'label': '覆盖', 'required': true},
            'env': {
              'kind': 'select',
              'label': '环境',
              'required': true,
              'options': [
                {'id': 'dev', 'label': '开发'},
                {'id': 'prod', 'label': '生产'},
              ],
            },
            'tags': {
              'kind': 'multiSelect',
              'label': '标签',
              'maxItems': 1,
              'options': [
                {'id': 'x', 'label': '标签一'},
                {'id': 'y', 'label': '标签二'},
              ],
            },
            'memo': {'kind': 'string', 'label': '备注'},
          },
        }),
      ]);
      expect(find.text('必填'), findsNothing);
      await tap(tester, '允许');
      expect(find.text('必填'), findsNWidgets(3));
      expect(find.textContaining('有内容没填好'), findsOneWidget);

      Finder input(int index) => find.byType(TextField).at(index);
      await tester.enterText(input(0), '长');
      await tester.enterText(input(1), '1.5');
      await tester.enterText(input(2), 'abc');
      await tap(tester, '标签一');
      await tap(tester, '标签二');
      for (final error in ['至少 2 个字', '请输入整数', '请输入数字', '最多选 1 项']) {
        expect(find.text(error), findsOneWidget, reason: error);
      }
      await tester.enterText(input(0), '太长的名称');
      await tester.enterText(input(1), '11');
      await settle(tester);
      expect(find.text('最多 4 个字'), findsOneWidget);
      expect(find.text('不能大于 10'), findsOneWidget);
      await tester.enterText(input(1), '0');
      await settle(tester);
      expect(find.text('不能小于 1'), findsOneWidget);
      await tap(tester, '允许');
      expect(sent<AnswerQuestion>(), isEmpty);

      await tester.enterText(input(0), '名称');
      await tester.enterText(input(1), '8');
      await tester.enterText(input(2), '0.5');
      for (final text in ['标签二', '否', '生产', '允许']) {
        await tap(tester, text);
      }
      expect(answer().toJson(), {
        'selected': ['accept'],
        'text': '',
        'mcpContent': {
          'name': '名称',
          'port': 8,
          'ratio': 0.5,
          'force': false,
          'env': 'prod',
          'tags': ['x'],
        },
      });
    });

    testWidgets('拒绝 MCP 表单时不带已填的内容', (tester) async {
      await open(tester, [
        _elicitation({
          'type': 'form',
          'fields': {
            'name': {'kind': 'string', 'label': '名称', 'required': true},
          },
        }),
      ]);
      await tester.enterText(find.byType(TextField), '草稿');
      await tap(tester, '拒绝');
      expect(answer().toJson(), {
        'selected': ['decline'],
        'text': '',
      });
    });
  });

  group('MCP 网址', () {
    const url = 'https://example.com/login?state=abc';
    late _Browser browser;
    setUp(() => UrlLauncherPlatform.instance = browser = _Browser());

    testWidgets('显示完整网址，电脑接受后才打开', (tester) async {
      await open(tester, [
        _elicitation({'type': 'url', 'url': url}),
      ]);
      expect(find.text(url), findsOneWidget);
      await tap(tester, '确认并打开');
      expect(browser.opened, isEmpty);
      link().reply<AnswerQuestion>(const Ok());
      await settle(tester);
      expect(browser.opened, [url]);
    });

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

    testWidgets('夹带用户名的网址不能打开', (tester) async {
      await open(tester, [
        _elicitation({'type': 'url', 'url': 'https://example.com@evil.test/'}),
      ]);
      expect(find.text('网址无法安全展示，已阻止打开。'), findsOneWidget);
      expect(enabled(tester, '确认并打开'), isFalse);
      expect(enabled(tester, '拒绝'), isTrue);
    });
  });

  group('提问卡', () {
    QuestionBatchAnswers? answers() => (sent<SendTurn>().last.command as SendTurn).answers;
    final own = find.byType(TextField);

    testWidgets('逐题选、改选和取消，自己输入，答完一起发送', (tester) async {
      await open(tester, [batch('q')], running: null);
      expect(find.text('2 个问题等你回答'), findsOneWidget);
      expect(find.textContaining('推荐'), findsNWidgets(3));
      expect(enabled(tester, '发送'), isFalse);
      await tap(tester, 'JSON');
      expect(find.text('还有 1 题没答，可以跳过'), findsOneWidget);
      expect(enabled(tester, '发送 1 个回答'), isTrue);
      await tap(tester, 'JSON');
      expect(enabled(tester, '发送'), isFalse);
      await tap(tester, 'JSON');
      await tester.enterText(own.last, ' 财务 ');
      await settle(tester);
      expect(find.text('其余按推荐'), findsNothing);
      await tap(tester, '发送');
      expect(answers()!.toJson(), {
        'itemId': 'q',
        'results': [
          {'option': 1},
          {'text': '财务'},
        ],
      });
    });

    testWidgets('自己输入最多 2000 个码点，带肤色的表情按两个算', (tester) async {
      await open(tester, [batch('q')], running: null);
      await tester.enterText(own.last, '${'字' * 1999}👍🏽');
      await settle(tester);
      await tap(tester, '发送 1 个回答');
      final text = (answers()!.toJson()['results']! as List).last['text'] as String;
      expect(text.runes, hasLength(2000));
    });

    testWidgets('自己输入没写内容算没答，换成选项后写过的话还在', (tester) async {
      await open(tester, [batch('q')], running: null);
      await tester.tap(own.first);
      await settle(tester);
      expect(enabled(tester, '发送'), isFalse);
      await tester.enterText(own.first, '都要');
      await settle(tester);
      await tap(tester, 'JSON');
      expect(find.text('都要'), findsOneWidget);
      await tap(tester, '发送 1 个回答');
      expect(answers()!.toJson()['results'], [
        {'option': 1},
        <String, Object?>{},
      ]);
    });

    testWidgets('一题没选时全部按推荐，选了一部分时只补没答的，点一下就发送', (tester) async {
      await open(tester, [batch('q')], running: null);
      await tap(tester, '全部按推荐');
      expect(answers()!.toJson()['results'], [
        {'option': 0},
        {'option': 0},
      ]);
      expect(enabled(tester, '发送'), isFalse);
      await fail<SendTurn>(tester, 'TurnBusy');
      await tap(tester, 'CSV  推荐');
      await tap(tester, '所有人');
      await tap(tester, '其余按推荐');
      expect(answers()!.toJson()['results'], [
        {'option': 0},
        {'option': 1},
      ]);
    });

    testWidgets('发出后到卡片更新前不能改也不能再发，更新后显示每题的结果', (tester) async {
      await open(tester, [batch('q')], running: null);
      await tap(tester, 'JSON');
      await tap(tester, '发送 1 个回答');
      link().reply<SendTurn>(turn('t2', ExecutionStatus.running));
      await settle(tester);
      expect(enabled(tester, '发送 1 个回答'), isFalse);
      await tap(tester, 'CSV  推荐');
      expect(conversation.batch.value!.picks.first.choice, 1);
      await receive(
        tester,
        updated(
          2,
          batch('q', status: QuestionBatchItemStatus.answered, results: const [BatchResult(option: 1), BatchResult()]),
        ),
      );
      await tap(tester, '回答了 1 题，跳过 1 题：JSON');
      for (final text in ['哪种格式？', 'JSON', '谁可以导出？', '跳过']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.byType(ActionButton), findsNothing);
    });

    for (final rejected in [false, true]) {
      testWidgets('回答${rejected ? '被拒绝' : '被接受'}前后离开，卡片恢复等待后重新打开时填回来', (tester) async {
        await open(tester, [batch('q')], running: 't');
        await tap(tester, 'JSON');
        await tester.enterText(own.last, '财务');
        await settle(tester);
        await tap(tester, '发送');
        final answered = batch(
          'q',
          status: QuestionBatchItemStatus.answered,
          results: const [
            BatchResult(option: 1),
            BatchResult(text: '财务'),
          ],
        );
        await receive(tester, updated(2, answered));
        expect(conversation.batch.value, isNull);
        await tester.pumpWidget(const SizedBox());
        conversation.close();
        if (rejected) {
          await fail<SteerTurn>(tester, 'SteerUnconfirmed');
        } else {
          link().reply<SteerTurn>(turn('t', ExecutionStatus.running));
        }
        await settle(tester);

        conversation.open();
        link().reply<GetSnapshot>(snapshot(4, [batch('q')]));
        await settle(tester);
        final draft = conversation.batch.value!;
        expect([for (final pick in draft.picks) (pick.choice, pick.text)], [(1, ''), (BatchPick.own, '财务')]);
        expect(conversation.batchLocked, isFalse);
      });
    }

    testWidgets('全部答完和跳过的显示，回答不再重复画成消息', (tester) async {
      UserMessageItem reply(String id, {String? text}) => UserMessageItem(
        id: id,
        turnId: 't',
        status: 'completed',
        text: 'Q: 哪种格式？',
        answersTo: AnswersTo(itemId: 'a', text: text),
      );
      await open(tester, [
        batch(
          'a',
          status: QuestionBatchItemStatus.answered,
          results: const [
            BatchResult(option: 0),
            BatchResult(text: '财务'),
          ],
        ),
        reply('u1'),
        reply('u2', text: '先做简单的'),
        batch('b', status: QuestionBatchItemStatus.skipped),
      ]);
      // 跳过的一直写出问题，回答过的点开才有。
      expect(find.text('哪种格式？'), findsOneWidget);
      await tap(tester, '已回答：CSV · 财务');
      expect(find.text('哪种格式？'), findsNWidgets(2));
      for (final text in ['CSV', '财务', '先做简单的', '跳过了 2 个问题']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.textContaining('Q: '), findsNothing);
      expect(conversation.timeline!.rows.map((row) => row.id), ['a', 'u2', 'b']);
    });

    testWidgets('一题都没答时只写跳过几题，不留空的回答', (tester) async {
      await open(tester, [
        batch('a', status: QuestionBatchItemStatus.answered, results: const [BatchResult(), BatchResult()]),
      ]);
      expect(find.text('回答了 0 题，跳过 2 题'), findsOneWidget);
    });

    testWidgets('电脑不支持时只能看，写明要升级', (tester) async {
      const host = Welcome(versions: protocolVersions, version: 4, features: PeerFeatures(snapshotPaging: true));
      await open(tester, [batch('q')], running: null, host: host);
      expect(find.textContaining('升级后才能'), findsOneWidget);
      expect(find.byType(ActionButton), findsNothing);
      await tap(tester, 'JSON');
      await tester.tap(own.first);
      await settle(tester);
      expect(conversation.batch.value, isNull);
    });

    testWidgets('断线和滚动不丢已选的，断线时不能发送', (tester) async {
      await open(tester, [batch('q')], running: null);
      await tap(tester, 'JSON');
      await tester.enterText(own.last, '财务');
      await drop(tester);
      expect(enabled(tester, '发送'), isFalse);
      expect(find.text('连上电脑后才能提交。'), findsOneWidget);
      await resume(tester);
      expect(find.text('财务'), findsOneWidget);
      expect(enabled(tester, '发送'), isTrue);
    });

    testWidgets('打开时定位到提问卡，滚出画面后提示，点提示回到它', (tester) async {
      await open(
        tester,
        [
          for (var i = 0; i < 30; i++) user('a$i', '前 $i'),
          batch('q'),
          for (var i = 0; i < 30; i++) user('b$i', '后 $i'),
        ],
        height: 700,
        running: null,
      );
      final tip = find.ancestor(of: find.textContaining('等你回答'), matching: find.bySubtype<FilledButton>());
      await tester.pumpAndSettle();
      expect(find.text('1. 哪种格式？').hitTestable(), findsOneWidget);
      expect(tip, findsNothing);
      await tester.tap(find.byTooltip('回到底部'));
      await tester.pumpAndSettle();
      expect(find.text('后 29').hitTestable(), findsOneWidget);
      expect(find.descendant(of: tip, matching: findLine(LineIcons.caretUp)), findsOneWidget);
      await tester.tap(tip);
      await tester.pumpAndSettle();
      expect(find.text('1. 哪种格式？').hitTestable(), findsOneWidget);
      expect(tip, findsNothing);
      await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 1500));
      await tester.pumpAndSettle();
      expect(find.descendant(of: tip, matching: findLine(LineIcons.caretDown)), findsOneWidget);
      // 两个按钮并排，都点得到。
      expect(tip.hitTestable(), findsOneWidget);
      expect(find.byTooltip('回到底部').hitTestable(), findsOneWidget);
    });

    testWidgets('最后一条是提问卡时打开停在底部，新内容照常跟随', (tester) async {
      await open(tester, [for (var i = 0; i < 30; i++) user('a$i', '前 $i'), batch('q')], height: 900, running: null);
      await tester.pumpAndSettle();
      expect(find.text('全部按推荐').hitTestable(), findsOneWidget);
      expect(find.byTooltip('回到底部'), findsNothing);
    });
  });

  testWidgets('派活授权写明派给谁和权限', (tester) async {
    await open(tester, [_delegation()]);
    expect(find.text('委派给 Pi'), findsOneWidget);
    expect(find.text('当前对话为“自动”。委派 Pi 任务需要“完全访问”。'), findsOneWidget);
    expect(find.text('跑完整测试\n再汇总结果'), findsOneWidget);
    await tap(tester, '拒绝');
    final command = sent<DecideDelegation>().single.command as DecideDelegation;
    expect((command.delegationId, command.decision), ('d', DelegationDecision.deny));
  });

  testWidgets('派给搭档的活要授权时写明搭档的名字和 Agent', (tester) async {
    await open(tester, [
      _delegation(partner: {'id': 'p', 'name': '代码审查'}),
    ]);
    expect(find.text('委派给搭档“代码审查” · Pi'), findsOneWidget);
  });

  testWidgets('派活授权的内容被截短时只能拒绝，收到完整内容后才能授权', (tester) async {
    await open(tester, const [], first: snapshot(1, [_delegation()], truncated: ['d-item']));
    expect(find.text('内容不全，请到电脑上查看完整内容'), findsOneWidget);
    expect(
      [
        for (final label in ['本次允许', '本对话允许', '拒绝']) enabled(tester, label),
      ],
      [false, false, true],
    );
    await tester.tap(find.text('本次允许'));
    await settle(tester);
    expect(sent<DecideDelegation>(), isEmpty);
    await receive(tester, updated(2, _delegation()));
    expect(find.text('内容不全，请到电脑上查看完整内容'), findsNothing);
    await wait(tester);
    await tap(tester, '本次允许');
    expect((sent<DecideDelegation>().single.command as DecideDelegation).decision, DelegationDecision.allowOnce);
  });
}
