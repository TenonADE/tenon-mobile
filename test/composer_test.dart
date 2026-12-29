import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/app_shell.dart';
import 'package:tenon_mobile/ui/appearance_page.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/uploads.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_picker.dart';
import 'items.dart';
import 'line_icons.dart';

void main() {
  /// 打开对话 `s`，它的 Agent 是 `r`，权限是“自动”。
  Future<(FakeDesk, Computers)> open(
    WidgetTester tester, {
    Map<String, Object?> more = const {},
    RelayTier? tier,
    bool running = false,
    bool suggestions = false,
  }) async {
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..settings = PeerFeatures(inputSuggestions: suggestions)
      ..relayTier = tier
      ..runtimes = [runtime('r', harness: 'claude', steer: true, planMode: true)]
      ..sessions = [session('s', title: '主对话', more: more)]
      ..entities['s'] = [turn('t', running ? ExecutionStatus.running : ExecutionStatus.completed)]
      ..items['s'] = [agent('a', '开始')]
      ..usage['s'] = const UsageUpdated(
        sessionId: 's',
        seq: 1,
        runId: 'r',
        inputTokens: 1,
        outputTokens: 1,
        contextUsedTokens: 50000,
        contextLimitTokens: 200000,
      );
    final computers = await tester.openChat([desk], find.text('开始'));
    await tester.waitFor(() => computers.all.single.runtimes.isNotEmpty);
    await tester.pump();
    return (desk, computers);
  }

  Iterable<C> sent<C extends Command>(FakeDesk desk) => desk.commands.whereType<C>();
  final input = find.byType(TextField);

  /// 点列表上面的空白处收起。
  Future<void> dismiss(WidgetTester tester) async {
    await tester.tapAt(const Offset(10, 60));
    await tester.pumpAndSettle();
  }

  /// 和真实的电脑一样：配置随这一轮生效，再推送新的会话。
  void accept(FakeDesk desk, {Map<String, Object?> more = const {}}) => desk.answer = (request) {
    if (request.command case SendTurn(:final config)) {
      if (config != null) {
        desk.changeSessions([
          session('s', title: '主对话', more: {...more, 'config': config.toJson()}),
        ]);
      }
      return Response(requestId: request.requestId, result: turn('n', ExecutionStatus.completed));
    }
    return null;
  };

  Future<(FakeDesk, Computers)> suggest(WidgetTester tester, String text) async {
    final (desk, computers) = await open(tester, running: true, suggestions: true);
    await tester.waitFor(() => desk.credited.contains('s'));
    expect(sent<SuggestInput>(desk), isEmpty);
    desk.answer = (request) => request.command is SuggestInput
        ? Response(
            requestId: request.requestId,
            result: InputSuggestion(text: text),
          )
        : null;
    return (desk, computers);
  }

  testWidgets('一轮完成后只提示，点填入或按 Tab 写成草稿，光标在末尾，不发送', (tester) async {
    const text = '继续跑测试';
    final (desk, computers) = await suggest(tester, text);
    final draft = computers.all.single.conversation('s').draft;
    desk.emit(ended(2, 't'));
    await tester.show(find.text('填入'));
    expect(sent<SuggestInput>(desk).single.toJson(), const SuggestInput(sessionId: 's', turnId: 't').toJson());
    expect(tester.widget<TextField>(input).decoration!.hintText, text);
    expect(draft.text, isEmpty);
    expect(find.bySemanticsLabel('填入'), findsOneWidget);
    await tester.tapOn(find.text('填入'));
    expect(find.text('填入'), findsNothing);
    expect(draft.text, text);
    expect(draft.selection, TextSelection.collapsed(offset: text.length));
    await tester.enterText(input, '');
    await tester.show(find.text('填入'));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(draft.text, text);
    expect(draft.selection, TextSelection.collapsed(offset: text.length));
    expect(sent<SuggestInput>(desk), hasLength(2));
    expect(sent<SendTurn>(desk), isEmpty);
  });

  testWidgets('草稿、换 Agent、退到后台都不请求，清空再输入立即撤下建议', (tester) async {
    final (desk, computers) = await suggest(tester, '下一句');
    final chat = computers.all.single.conversation('s');
    await tester.enterText(input, ' ');
    desk.emit(ended(2, 't'));
    await tester.waitFor(() => !chat.running);
    expect(sent<SuggestInput>(desk), isEmpty);
    chat.switchAgent(chat.session!, runtime('other'), null, chat.session!.config);
    await tester.enterText(input, '');
    await tester.pump();
    expect(chat.suggestionTurnId, isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    chat.keepAgent();
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.show(find.text('填入'));
    await tester.enterText(input, '我来写');
    await tester.pump();
    expect(find.text('填入'), findsNothing);
    expect(sent<SuggestInput>(desk), hasLength(1));
  });

  testWidgets('选 /new 清空草稿并离开时，不为旧对话请求建议', (tester) async {
    final (desk, computers) = await suggest(tester, '下一句');
    final chat = computers.all.single.conversation('s');
    await tester.enterText(input, '/new');
    desk.emit(ended(2, 't'));
    await tester.waitFor(() => !chat.running);
    final before = sent<ListRuntimes>(desk).length;
    await tester.tapOn(find.text('/new').last);
    // 新建页的请求排在后面，它到了，前面多发的也一定到了。
    await tester.waitFor(() => sent<ListRuntimes>(desk).length > before);
    expect(chat.draft.text, isEmpty);
    expect(sent<SuggestInput>(desk), isEmpty);
  });

  testWidgets('切走后返回同一轮或开始新一轮，迟到的结果都作废', (tester) async {
    final (desk, computers) = await suggest(tester, '');
    final requests = <String>[];
    desk.answer = (request) {
      if (request.command is! SuggestInput) return null;
      requests.add(request.requestId);
      return const Pong();
    };
    desk.emit(ended(2, 't'));
    await tester.waitFor(() => requests.isNotEmpty);
    AppShell.open(tester.element(input), AppearancePage(computers.appearance, computers.view));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(AppearancePage))).pop();
    await tester.pumpAndSettle();
    await tester.waitFor(() => requests.length == 2);
    void reply(int index, String text) => desk.send(
      Response(
        requestId: requests[index],
        result: InputSuggestion(text: text),
      ),
    );
    reply(0, '离开前的建议');
    desk.emit(added(3, agent('first', '已返回')));
    await tester.show(find.text('已返回'));
    expect(find.text('填入'), findsNothing);
    desk.emit(started(4, 'next'));
    desk.emit(ended(5, 'next'));
    await tester.waitFor(() => requests.length == 3);
    expect(sent<SuggestInput>(desk).map((c) => c.turnId), ['t', 't', 'next']);
    reply(2, '新建议');
    await tester.show(find.text('新建议'));
    reply(1, '上一轮的建议');
    desk.emit(added(6, agent('marker', '已收到')));
    await tester.show(find.text('已收到'));
    expect(tester.widget<TextField>(input).decoration!.hintText, '新建议');
  });

  testWidgets('长建议最多多一行，窄屏英文两倍字号和横屏键盘下仍能填入', (tester) async {
    final text = 'Please check the mobile layout and run all tests. ' * 4;
    final (desk, _) = await suggest(tester, text);
    final height = tester.getSize(input).height;
    desk.emit(ended(2, 't'));
    await tester.show(find.text('填入'));
    final hint = tester.widget<Text>(find.text(text));
    expect(hint.maxLines, 2);
    expect(hint.overflow, TextOverflow.ellipsis);
    expect(tester.getSize(input).height - height, lessThanOrEqualTo(tester.getSize(find.text(text)).height / 2));
    tester.view.physicalSize = const Size(320 * 3, 844 * 3);
    tester.platformDispatcher
      ..localesTestValue = const [Locale('en')]
      ..textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(find.text('Insert'), findsOneWidget);
    tester.view.physicalSize = const Size(844 * 3, 390 * 3);
    tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 3);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(text)).maxLines, 1);
    await tester.tapOn(find.text('Insert'));
    expect(tester.widget<TextField>(input).controller!.text, text);
    expect(sent<SuggestInput>(desk), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('改模型、深度和权限随下一条消息生效，新对话也跟着用', (tester) async {
    final (desk, computers) = await open(tester);
    final computer = computers.all.single;
    accept(desk);
    await tester.tapOn(find.text('SMALL'));
    // 选完模型不收起，接着调它的选项。
    await tester.tapOn(find.text('DEEP').last);
    await tester.tapOn(find.byType(Slider));
    await tester.tapOn(find.byType(Switch));
    await dismiss(tester);
    await tester.tapOn(find.text('自动'));
    await tester.tapOn(find.text('仅计划'));
    expect(find.text('DEEP'), findsOneWidget);
    expect(find.text('仅计划'), findsOneWidget);
    expect(sent<SendTurn>(desk), isEmpty);

    await tester.enterText(input, '看看');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => computer.sessions!.single.config.modelId == 'deep');
    final picked = {
      'modelId': 'deep',
      'options': {'effort': 'high', 'fast': true},
      'permissionMode': 'auto',
      'planMode': true,
    };
    expect(sent<SendTurn>(desk).single.config!.toJson(), picked);
    await tester.waitFor(() => !computer.conversation('s').sending);
    expect(computer.choices.configOf(computer.runtimes.single).toJson(), picked);

    // 生效后以电脑上的为准，没再改就不带配置。
    desk.changeSessions([session('s', title: '主对话')]);
    await tester.show(find.text('自动'));
    await tester.enterText(input, '继续');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).length == 2);
    expect(sent<SendTurn>(desk).last.config, isNull);
  });

  testWidgets('正在回复时说明改动下一轮才生效，插话后仍留着', (tester) async {
    final (desk, computers) = await open(tester, running: true);
    // 正在回复时一直有动画，不能等它停。
    Future<void> close() async {
      await tester.tapAt(const Offset(10, 60));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tester.tapOn(find.text('SMALL'));
    expect(find.text('这一轮结束后才生效'), findsOneWidget);
    await close();
    await tester.tapOn(find.text('自动'));
    expect(find.textContaining('这一轮结束后才生效'), findsOneWidget);
    await tester.tapOn(find.text('编辑前询问'));
    await close();
    await tester.enterText(input, '先别动');
    await tester.pump();
    await tester.tapOn(find.byTooltip('插话'));
    await tester.waitFor(() => sent<SteerTurn>(desk).isNotEmpty);
    await tester.waitFor(() => !computers.all.single.conversation('s').sending);
    await tester.pump();
    expect(find.text('编辑前询问'), findsOneWidget);
  });

  testWidgets('没发出去时改过的权限留着，话题里改的不影响新对话', (tester) async {
    final more = {'topicOf': 'main'};
    final (desk, computers) = await open(tester, more: more);
    final computer = computers.all.single;
    final before = computer.choices.configOf(computer.runtimes.single).toJson();
    desk.answer = (request) => request.command is SendTurn
        ? Error(
            requestId: request.requestId,
            error: const CommandError(code: 'SessionBusy', message: 'busy'),
          )
        : null;
    await tester.tapOn(find.text('自动'));
    await tester.tapOn(find.text('编辑前询问'));
    await tester.enterText(input, '看看');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.show(find.textContaining('没有发出去'));
    expect(find.text('编辑前询问'), findsOneWidget);

    accept(desk, more: more);
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).length == 2 && !computer.conversation('s').sending);
    expect(sent<SendTurn>(desk).last.config!.permissionMode, PermissionMode.approvalRequired);
    expect(computer.choices.configOf(computer.runtimes.single).toJson(), before);
  });

  testWidgets('自动批准马上生效，开着时权限后面有图标，没改成时写明原因', (tester) async {
    final (desk, _) = await open(tester);
    var fail = true;
    desk.answer = (request) => switch (request.command) {
      SetUnattended() when fail => Error(
        requestId: request.requestId,
        error: const CommandError(code: 'Oops', message: '目录不见了'),
      ),
      SetUnattended(:final enabled) => Response(
        requestId: request.requestId,
        result: session('s', title: '主对话', more: {'unattended': enabled}),
      ),
      _ => null,
    };
    expect(findLine(LineIcons.shieldChecks), findsNothing);
    await tester.tapOn(find.text('自动'));
    await tester.tapOn(find.byType(Switch));
    await tester.show(find.textContaining('修改失败：'));
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

    fail = false;
    await tester.tapOn(find.byType(Switch));
    await tester.waitFor(() => tester.widget<Switch>(find.byType(Switch)).value);
    expect(find.textContaining('修改失败：'), findsNothing);
    expect(sent<SetUnattended>(desk).last.enabled, isTrue);
    expect(sent<SendTurn>(desk), isEmpty);
    await dismiss(tester);
    final icon = findLine(LineIcons.shieldChecks);
    final colors = tester.element(icon).colors;
    expect(tester.widget<LineIcon>(icon).color, colors.success);

    // 权限是红色时跟着用红色。
    await tester.tapOn(find.text('自动'));
    await tester.tapOn(find.text('完全访问'));
    await dismiss(tester);
    expect(find.text('完全访问'), findsOneWidget);
    expect(tester.widget<LineIcon>(icon).color, colors.error);
  });

  testWidgets('走基础中继时自动批准只能关，照片和文件先说明不能发', (tester) async {
    await open(tester, tier: RelayTier.ordinary);
    await tester.tapOn(find.text('自动'));
    expect(find.text('现在走基础中继，看不到完整内容，不能打开。'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    await dismiss(tester);
    await tester.tapOn(find.byTooltip('添加'));
    await tester.tapOn(find.text('照片'));
    await tester.show(find.text('现在走基础中继，发不了照片和文件'));
  });

  testWidgets('键盘打开时不显示权限和用量，收起后回来', (tester) async {
    await open(tester);
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pumpAndSettle();
    expect(find.text('自动'), findsNothing);
    expect(find.text('25%'), findsNothing);
    expect(find.text('SMALL'), findsOneWidget);
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.text('自动'), findsOneWidget);
    await tester.tapOn(find.text('25%'));
    expect(find.text('上下文'), findsOneWidget);
  });

  testWidgets('平板接外接键盘时只多一条快捷栏，权限和用量照常显示', (tester) async {
    await open(tester);
    tester.view.physicalSize = const Size(1180 * 3, 820 * 3);
    tester.view.viewInsets = const FakeViewPadding(bottom: 69 * 3);
    await tester.pumpAndSettle();
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
  });

  testWidgets('没发送就打开别的页面，回来恢复原来的权限，写的话还在；弹层不算离开', (tester) async {
    final (_, computers) = await open(tester);
    await tester.enterText(input, '还没发');
    await tester.tapOn(find.text('自动'));
    await tester.tapOn(find.text('编辑前询问'));
    await tester.pumpAndSettle();
    await tester.tapOn(find.text('编辑前询问'));
    await dismiss(tester);
    expect(find.text('编辑前询问'), findsOneWidget);
    AppShell.open(tester.element(input), AppearancePage(computers.appearance, computers.view));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(AppearancePage))).pop();
    await tester.pumpAndSettle();
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('还没发'), findsOneWidget);
  });

  testWidgets('放不下时先省用量的文字，权限名称写全', (tester) async {
    await open(tester);
    expect(find.text('25%'), findsOneWidget);
    tester.view.physicalSize = const Size(320 * 3, 844 * 3);
    tester.platformDispatcher
      ..localesTestValue = const [Locale('en')]
      ..textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.tapOn(find.text('Auto'));
    await tester.tapOn(find.text('Ask before edits'));
    await tester.pumpAndSettle();
    expect(find.text('Ask before edits'), findsOneWidget);
    expect(find.text('25%'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏手机打开键盘时输入区不顶到标题，模型和选项一起滚动', (tester) async {
    final (_, computers) = await open(tester);
    computers.all.single.conversation('s').uploads.add(UploadFile('说明.md', pixel));
    tester.view.physicalSize = const Size(844 * 3, 390 * 3);
    tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 3);
    await tester.enterText(input, '一行\n两行\n三行\n四行');
    await tester.pumpAndSettle();
    expect(find.text('说明.md'), findsOneWidget);
    expect(tester.getTopLeft(input).dy, greaterThan(tester.getBottomLeft(find.text('主对话')).dy));
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    await tester.tapOn(find.text('SMALL'));
    await tester.tapOn(find.text('DEEP').last);
    await tester.ensureVisible(find.byType(Slider));
    await tester.tapOn(find.byType(Slider));
    expect(computers.all.single.conversation('s').configOf(session('s')).options?['effort'], 'high');
    expect(tester.takeException(), isNull);
  });

  testWidgets('从相册选的照片传完后能单独发出，太大的不加并说明', (tester) async {
    final picker = FakePicker(pixel);
    FilePickerPlatform.instance = picker;
    final (desk, computers) = await open(tester);
    accept(desk);
    Future<void> pick(String kind) async {
      await tester.tapOn(find.byTooltip('添加'));
      await tester.tapOn(find.text(kind));
    }

    final uploads = computers.all.single.conversation('s').uploads;
    await pick('照片');
    await tester.waitFor(() => uploads.files.length == 1 && uploads.ready);
    final id = uploads.files.single.id;
    picker
      ..name = '录像.mov'
      ..bytes = Uint8List(maxUploadSize + 1);
    await pick('文件');
    await tester.show(find.text('录像.mov 超过 20 MB'));
    expect(uploads.files, hasLength(1));

    // 提示会盖住发送，等它自己消失。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty && uploads.files.isEmpty);
    final turn = sent<SendTurn>(desk).single;
    expect(turn.text, '');
    expect(turn.attachments, [id]);
  });

  testWidgets('没传成的点开可以重试或移除', (tester) async {
    final (desk, computers) = await open(tester);
    final uploads = computers.all.single.conversation('s').uploads;
    desk.answer = (request) => request.command is UploadAttachment
        ? Error(
            requestId: request.requestId,
            error: const CommandError(code: 'Oops', message: '磁盘满了'),
          )
        : null;
    uploads.add(UploadFile('说明.md', pixel));
    final failed = mark('说明.md 没传成，点开重试或移除');
    await tester.show(failed);
    desk.answer = null;
    await tester.tapOn(failed);
    await tester.tapOn(find.text('重试'));
    await tester.waitFor(() => uploads.ready);
    expect(uploads.files, hasLength(1));
    await tester.tapOn(mark('移除 说明.md'));
    expect(find.text('说明.md'), findsNothing);
  });
}
