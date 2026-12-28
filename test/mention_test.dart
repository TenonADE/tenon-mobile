import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/item_rows.dart';
import 'package:tenon_mobile/ui/partner_row.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

Partner partner(String id, String name, {String? description}) => Partner(
  id: id,
  name: name,
  runtimeId: 'r',
  config: const SessionConfig(modelId: 'big'),
  description: description,
);

void main() {
  /// 打开会话 `s`，[running] 时正在回复。
  Future<(FakeDesk, Computers)> open(
    WidgetTester tester, {
    List<Partner>? partners,
    bool running = false,
    Map<String, Object?> more = const {},
  }) async {
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..runtimes = [runtime('r', harness: 'claude', steer: true)]
      ..partners = partners
      ..sessions = [session('s', title: '主对话', more: more)]
      ..entities['s'] = [if (running) turn('t', ExecutionStatus.running)]
      ..items['s'] = [agent('a', '开始')];
    final computers = await tester.openChat([desk], find.text('开始'));
    final computer = computers.all.single;
    await tester.waitFor(() => computer.runtimes.isNotEmpty && (partners == null || computer.partners != null));
    await tester.waitFor(() => desk.credited.contains('s'));
    await tester.pump();
    return (desk, computers);
  }

  final two = [partner('review', '代码审查', description: '只读审查改动'), partner('test', '跑测试')];
  final input = find.byType(TextField);
  final plus = find.byTooltip('添加');
  final button = find.text('@ 搭档');

  /// 从加号里选搭档。
  Future<void> mention(WidgetTester tester) async {
    await tester.tapOn(plus);
    await tester.tapOn(button);
  }

  Finder row(String name) => find.widgetWithText(PartnerRow, name);
  String text(WidgetTester tester) => tester.widget<TextField>(input).controller!.text;
  Iterable<C> sent<C extends Command>(FakeDesk desk) => desk.commands.whereType<C>();
  List<Object?>? refs(List<PartnerRef>? partners) => partners?.map((item) => item.toJson()).toList();
  const review = {'id': 'review', 'name': '代码审查'};

  /// 键入 [value]，光标在末尾。
  Future<void> type(WidgetTester tester, String value) async {
    await tester.showKeyboard(input);
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// 收到这条命令就回 [error]。
  void refuse<C extends Command>(FakeDesk desk, ProtocolError error) =>
      desk.answer = (request) => request.command is C ? Error(requestId: request.requestId, error: error) : null;

  testWidgets('点按钮列出搭档，选中后写进正文，随下一轮发出', (tester) async {
    final (desk, computers) = await open(tester, partners: two);
    desk.answer = (request) => request.command is SendTurn
        ? Response(requestId: request.requestId, result: turn('n', ExecutionStatus.running))
        : null;
    await type(tester, '改完让');
    await mention(tester);
    expect(find.byType(PartnerRow), findsNWidgets(2));
    expect(find.text('只读审查改动'), findsOneWidget);
    expect(find.text('BIG'), findsNWidgets(2));
    await tester.tapOn(row('代码审查'));
    expect(find.byType(PartnerRow), findsNothing);
    expect(text(tester), '改完让 @代码审查 ');

    // 再选一次也只带一个。
    await mention(tester);
    await tester.tapOn(row('代码审查'));
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(sent<SendTurn>(desk).single.text, '改完让 @代码审查 @代码审查');
    expect(refs(sent<SendTurn>(desk).single.partners), [review]);
    final draft = computers.all.single.conversation('s').draft;
    await tester.waitFor(() => draft.text.isEmpty);
    expect(draft.partners, isEmpty);
  });

  testWidgets('键入 @ 按名字筛选，选中后随插话发出，光标后面的文字留着', (tester) async {
    final (desk, _) = await open(tester, partners: two, running: true);
    await type(tester, '@');
    expect(find.byType(PartnerRow), findsNWidgets(2));
    await type(tester, '@审查');
    expect(row('代码审查'), findsOneWidget);
    expect(row('跑测试'), findsNothing);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: '@审查 看看', selection: TextSelection.collapsed(offset: 3)),
    );
    await tester.pump();
    await tester.tapOn(row('代码审查'));
    expect(text(tester), '@代码审查 看看');
    await tester.tapOn(find.byTooltip('插话'));
    await tester.waitFor(() => sent<SteerTurn>(desk).isNotEmpty);
    expect(sent<SteerTurn>(desk).single.text, '@代码审查 看看');
    expect(refs(sent<SteerTurn>(desk).single.partners), [review]);
  });

  testWidgets('没有相符的、紧跟空格、写完一句和邮箱都不列出，关掉后接着写也不再列出', (tester) async {
    await open(tester, partners: [...two, partner('ann', 'Ann Lee')]);
    for (final value in ['@没有', '@ ', '@审查。', 'me@', '@Ann.']) {
      await type(tester, value);
      expect(find.byType(PartnerRow), findsNothing, reason: value);
    }
    await type(tester, '@ann l');
    expect(row('Ann Lee'), findsOneWidget);

    await type(tester, '找@');
    expect(find.byType(PartnerRow), findsNWidgets(3));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(PartnerRow), findsNothing);
    await type(tester, '找@审');
    expect(find.byType(PartnerRow), findsNothing);
    // 删掉重写是新的一次。
    await type(tester, '找');
    await type(tester, '找@');
    expect(find.byType(PartnerRow), findsNWidgets(3));
  });

  testWidgets('正文里的 @名字 删掉就不再带，自己打的名字不算', (tester) async {
    final (desk, _) = await open(tester, partners: two);
    await mention(tester);
    await tester.tapOn(row('代码审查'));
    await mention(tester);
    await tester.tapOn(row('跑测试'));
    expect(text(tester), '@代码审查 @跑测试 ');
    await type(tester, '@跑测试 跑一遍');
    await type(tester, '@跑测试 跑一遍，不用 @代码审查 ');
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(refs(sent<SendTurn>(desk).single.partners), [
      {'id': 'test', 'name': '跑测试'},
    ]);
  });

  testWidgets('名字开头相同的两个搭档，删掉短的只留长的', (tester) async {
    final (desk, _) = await open(tester, partners: [partner('a', '审查'), partner('b', '审查二号')]);
    for (final name in ['审查二号', '审查']) {
      await mention(tester);
      await tester.tapOn(find.descendant(of: find.byType(PartnerRow), matching: find.text(name)));
    }
    await type(tester, '@审查二号 看看');
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(refs(sent<SendTurn>(desk).single.partners), [
      {'id': 'b', 'name': '审查二号'},
    ]);
  });

  testWidgets('这一轮不能派活时保留输入和 @，提示结束后再发，再发仍带着', (tester) async {
    final (desk, _) = await open(tester, partners: two, running: true);
    refuse<SteerTurn>(desk, const CommandError(code: 'TurnBusy', message: 'This turn cannot delegate'));
    await mention(tester);
    await tester.tapOn(row('代码审查'));
    await tester.tapOn(find.byTooltip('插话'));
    await tester.show(find.text('没有发出去：这一轮结束后再发'));
    expect(text(tester), '@代码审查 ');

    desk
      ..answer = null
      ..emit(ended(2, 't'));
    await tester.waitFor(() => find.byTooltip('停止').evaluate().isEmpty);
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(refs(sent<SendTurn>(desk).single.partners), [review]);
  });

  testWidgets('没有 @ 搭档时，TurnBusy 仍提示对话正忙', (tester) async {
    final (desk, _) = await open(tester, partners: two, running: true);
    refuse<SteerTurn>(desk, const CommandError(code: 'TurnBusy', message: 'Waiting for a plugin'));
    await type(tester, '再快点');
    await tester.tapOn(find.byTooltip('插话'));
    await tester.show(find.text('没有发出去：对话正忙，稍后再试'));
  });

  for (final (error, notice) in [
    (const CommandError(code: 'NotFound', message: 'Unknown partner'), '没有发出去：@ 的搭档已被删除，去掉后再发'),
    (const UnsupportedCapability(runtimeId: 'r', capability: Capability.sessionMcp), '没有发出去：这个 Agent 不能委派给搭档，去掉 @ 再发'),
  ]) {
    testWidgets('电脑不接受时保留输入：$notice', (tester) async {
      final (desk, _) = await open(tester, partners: two);
      refuse<SendTurn>(desk, error);
      await mention(tester);
      await tester.tapOn(row('代码审查'));
      await tester.tapOn(find.byTooltip('发送'));
      await tester.show(find.text(notice));
      expect(text(tester), '@代码审查 ');
    });
  }

  for (final (reason, partners) in [('电脑不支持', null), ('电脑上没有搭档', const <Partner>[])]) {
    testWidgets('$reason时加号里没有搭档，键入 @ 也不列出', (tester) async {
      final (_, computers) = await open(tester, partners: partners);
      await tester.tapOn(plus);
      expect(find.text('照片'), findsOneWidget);
      expect(button, findsNothing);
      await tester.tapAt(const Offset(10, 60));
      await tester.pumpAndSettle();
      await type(tester, '@');
      expect(find.byType(PartnerRow), findsNothing);
      expect(computers.all.single.partners, partners);
    });
  }

  testWidgets('只读会话没有输入框和按钮', (tester) async {
    await open(tester, partners: two, more: {'readOnly': true});
    expect(input, findsNothing);
    expect(plus, findsNothing);
  });

  testWidgets('由其他电脑的 Agent 运行的对话也能用', (tester) async {
    await open(
      tester,
      partners: two,
      more: {
        'remote': {'peerId': 'other', 'projectId': 'p'},
      },
    );
    await mention(tester);
    expect(find.byType(PartnerRow), findsNWidgets(2));
  });

  testWidgets('重启后草稿里的 @ 还在', (tester) async {
    final (_, computers) = await open(tester, partners: two);
    await mention(tester);
    await tester.tapOn(row('代码审查'));
    expect(await tester.savedDrafts(), {
      's': {
        'text': '@代码审查 ',
        'partners': [review],
      },
    });
    final again = (await tester.runAsync(Computers.load))!;
    addTearDown(again.dispose);
    final draft = again.all.single.conversation('s').draft;
    expect(draft.text, computers.all.single.conversation('s').draft.text);
    expect(refs(draft.partners), [review]);
  });

  testWidgets('新建对话的第一条消息也能带', (tester) async {
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..runtimes = [runtime('r', harness: 'claude')]
      ..partners = two
      ..answer = (request) => switch (request.command) {
        CreateSession() => Response(requestId: request.requestId, result: session('new')),
        SendTurn() => Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running)),
        _ => null,
      };
    final computers = await tester.pairWith([desk]);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      await tester.runAsync(desk.host.close);
    });
    await tester.pumpWidget(TenonApp(computers));
    final computer = computers.all.single;
    await tester.waitFor(() => computer.sessions != null && computer.partners != null);
    await tester.tapOn(find.byTooltip('新对话'));
    await tester.waitFor(() => computer.newTask.runtimes != null);
    await tester.tapOn(find.byTooltip('添加'));
    await tester.tapOn(find.text('@ 搭档'));
    await tester.tapOn(row('代码审查'));
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(sent<SendTurn>(desk).single.text, '@代码审查');
    expect(refs(sent<SendTurn>(desk).single.partners), [review]);
    expect(computer.newTask.text.partners, isEmpty);
  });

  testWidgets('外接键盘按 ⌘ 或 Ctrl 加 Enter 发送一次，长按不重复，单独按 Enter 交给系统换行', (tester) async {
    final (desk, computers) = await open(tester);
    desk.answer = (request) => request.command is SendTurn
        ? Response(requestId: request.requestId, result: turn('n', ExecutionStatus.completed))
        : null;
    final draft = computers.all.single.conversation('s').draft;
    // 空内容不发送，也不换行。
    await tester.showKeyboard(input);
    expect(await tester.pressEnter(modifier: LogicalKeyboardKey.metaLeft), isTrue);
    await type(tester, '  ');
    expect(await tester.pressEnter(modifier: LogicalKeyboardKey.controlLeft), isTrue);
    await type(tester, '第一句');
    expect(await tester.pressEnter(), isFalse);
    expect(sent<SendTurn>(desk), isEmpty);

    for (final (index, key) in [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.controlLeft].indexed) {
      await type(tester, '第 $index 句');
      expect(await tester.pressEnter(modifier: key, repeats: 3), isTrue);
      await tester.waitFor(() => draft.text.isEmpty);
      expect(sent<SendTurn>(desk).map((turn) => turn.text), [for (var i = 0; i <= index; i++) '第 $i 句']);
    }

    // 按住不放时又写了字，也不跟着发出。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await type(tester, '第三句');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.waitFor(() => draft.text.isEmpty);
    await type(tester, '还没写完');
    expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter), isTrue);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(seconds: 1));
    expect(sent<SendTurn>(desk), hasLength(3));
    expect(draft.text, '还没写完');
  });

  testWidgets('拼音没选定、列着搭档、断线时按 ⌘Enter 都不发送', (tester) async {
    final (desk, computers) = await open(tester, partners: two);
    await tester.showKeyboard(input);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '改 wan',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 2, end: 5),
      ),
    );
    await tester.pump();
    expect(await tester.pressEnter(modifier: LogicalKeyboardKey.metaLeft), isTrue);

    await type(tester, '@审查');
    expect(row('代码审查'), findsOneWidget);
    expect(await tester.pressEnter(modifier: LogicalKeyboardKey.metaLeft), isTrue);
    expect(row('代码审查'), findsOneWidget);

    await type(tester, '改完了');
    desk.cut();
    await tester.waitFor(() => computers.all.single.status != ConnectionStatus.open);
    expect(await tester.pressEnter(modifier: LogicalKeyboardKey.metaLeft), isTrue);
    expect(sent<SendTurn>(desk), isEmpty);
    expect(text(tester), '改完了');
  });

  testWidgets('正在回复时按 ⌘Enter 插话', (tester) async {
    final (desk, _) = await open(tester, running: true);
    await type(tester, '先看测试');
    await tester.pressEnter(modifier: LogicalKeyboardKey.metaLeft);
    await tester.waitFor(() => sent<SteerTurn>(desk).isNotEmpty);
    expect(sent<SteerTurn>(desk).single.text, '先看测试');
    expect(sent<SendTurn>(desk), isEmpty);
  });

  testWidgets('用户消息里 @ 的搭档和正文区分开，没 @ 的同样写法不算', (tester) async {
    final (desk, _) = await open(tester, partners: two);
    desk.emit(
      added(
        2,
        UserMessageItem.fromJson({
          ...user('u', '让 @代码审查 看看，@跑测试 不用').toJson(),
          'partners': [review],
        }),
      ),
    );
    final message = find.descendant(of: find.byType(Bubble), matching: find.text('让 @代码审查 看看，@跑测试 不用'));
    await tester.show(message);
    final link = tester.element(message).colors.mineLink;
    final marked = <String>[];
    tester.widget<Text>(message).textSpan!.visitChildren((span) {
      if (span case TextSpan(:final text?, :final style?) when style.color == link) marked.add(text);
      return true;
    });
    expect(marked, ['@代码审查']);
  });
}
