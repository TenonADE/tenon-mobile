import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/choose.dart';
import 'package:tenon_mobile/ui/computer_options.dart';
import 'package:tenon_mobile/ui/section.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';

class _Settings {
  Device device = const Device(id: 'host', name: '书房的 Mac');
  AgentApproval approval = const AgentApproval(sessions: true, superAgent: false);
  AssistSettings assist = const AssistSettings(
    title: AssistModel(mode: AssistModelMode.off),
    suggestion: AssistModel(mode: AssistModelMode.auto),
  );
  bool reject = false;
  bool old = false;

  Message? answer(Request request) {
    final Request(:command, :requestId) = request;
    if (old && command is GetGlobalDelegationTools) {
      return Error(
        requestId: requestId,
        error: const CommandError(code: 'PeerUnsupported', message: 'old'),
      );
    }
    if (reject && (command is SetProxySettings || command is SetAgentApproval || command is UpdateDevice)) {
      return Error(
        requestId: requestId,
        error: const CommandError(code: 'PermissionDenied', message: '无写入权限'),
      );
    }
    final result = switch (command) {
      UpdateDevice(:final name, :final icon) => device = Device(
        id: 'host',
        name: name == null ? device.name : name.value ?? '系统名称',
        icon: icon == null ? device.icon : icon.value,
      ),
      GetGlobalDelegationTools() => const GlobalDelegationTools(enabled: false),
      SetGlobalDelegationTools(:final enabled) => GlobalDelegationTools(enabled: enabled),
      GetAgentApproval() => approval,
      SetAgentApproval(:final sessions, :final superAgent) => approval = AgentApproval(
        sessions: sessions,
        superAgent: superAgent,
      ),
      GetAssistSettings() => assist,
      SetAssistSettings(:final title, :final suggestion) => assist = AssistSettings(
        title: title ?? assist.title,
        suggestion: suggestion ?? assist.suggestion,
      ),
      GetInstructionSettings() => const InstructionSettings(base: true, questionCards: true),
      SetInstructionSettings(:final questionCards) => InstructionSettings(base: true, questionCards: questionCards),
      GetProxySettings() => const ProxySettings(system: false),
      SetProxySettings(:final system) => ProxySettings(system: system),
      GetContextSettings() => const ContextSettings(autoRefreshPercent: 73),
      SetContextSettings(:final autoRefreshPercent) => ContextSettings(autoRefreshPercent: autoRefreshPercent),
      _ => null,
    };
    return result == null ? null : Response(requestId: requestId, result: result);
  }
}

Future<(FakeDesk, Computers, _Settings)> _open(WidgetTester tester, {bool old = false, PeerFeatures? features}) async {
  tester.usePhone();
  final settings = _Settings()..old = old;
  final desk = (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start();
  }))!;
  desk
    ..sessions = [session('s', title: '写周报')]
    ..runtimes = [
      for (final id in ['claude', 'codex', 'agy', 'grok', 'cursor']) runtime(id),
    ]
    ..displaySettings = !old
    ..settings = features ?? (old ? const PeerFeatures() : DaemonClient.features)
    ..answer = settings.answer;
  final computers = await tester.pairWith([desk]);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    computers.dispose();
    await tester.runAsync(desk.host.close);
  });
  await tester.waitFor(() => computers.all.single.sessions != null && computers.all.single.runtimes.isNotEmpty);
  computers.view.computer = computers.all.single.host.id;
  await tester.pumpWidget(TenonApp(computers));
  await tester.tapOn(find.byTooltip('设置'));
  await tester.tapOn(find.text('书房的 Mac'));
  await tester.waitFor(() => desk.commands.whereType<GetGlobalDelegationTools>().isNotEmpty);
  if (!old && features == null) await tester.show(find.text('73%'));
  return (desk, computers, settings);
}

Finder _row(String label) => find.widgetWithText(SettingRow, label);
Finder _option(String label) => find.widgetWithText(OptionRow, label);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.show(finder);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tapOn(finder);
}

void main() {
  testWidgets('改电脑名称和图标，设置、首页、对话使用同一名称，接收别处的改名', (tester) async {
    final (desk, computers, _) = await _open(tester);
    final computer = computers.all.single;
    await tester.tapOn(find.text('改名和图标'));
    await tester.enterText(find.byType(TextField), '  客厅  ');
    await _tap(tester, find.byTooltip('迷你主机'));
    await tester.tapOn(find.text('保存'));
    await tester.waitFor(() => computer.host.name == '客厅');
    await tester.pumpAndSettle();
    expect(desk.commands.whereType<UpdateDevice>().single.toJson(), {
      'type': 'UpdateDevice',
      'name': '客厅',
      'icon': {'type': 'builtin', 'name': 'mini-pc'},
    });
    expect((computer.icon as BuiltinIcon).name, 'mini-pc');
    expect(find.text('客厅'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.text('客厅'), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.text('客厅'), findsWidgets);
    await tester.tapOn(find.text('写周报'));
    expect(find.text('客厅'), findsWidgets);
    desk.send(
      const DeviceUpdated(
        device: Device(
          id: 'host',
          name: '办公室',
          icon: EmojiIcon(emoji: '⭐'),
        ),
      ),
    );
    await tester.show(find.text('办公室'));
    expect((computer.icon as EmojiIcon).emoji, '⭐');
  });

  testWidgets('只改表情时不写名称，恢复默认由电脑返回系统名和默认图标', (tester) async {
    final (desk, computers, _) = await _open(tester);
    await tester.tapOn(find.text('改名和图标'));
    await tester.tapOn(find.text('表情'));
    await _tap(tester, find.byTooltip('⭐'));
    await tester.tapOn(find.text('保存'));
    await tester.waitFor(() => computers.all.single.icon is EmojiIcon);
    await tester.pumpAndSettle();
    expect(desk.commands.whereType<UpdateDevice>().single.name, isNull);
    await tester.tapOn(find.text('改名和图标'));
    await _tap(tester, find.text('恢复默认'));
    await tester.tapOn(find.text('保存'));
    await tester.show(find.text('系统名称'));
    expect(computers.all.single.icon, isNull);
    expect(desk.commands.whereType<UpdateDevice>().last.toJson(), {'type': 'UpdateDevice', 'name': null, 'icon': null});
  });

  testWidgets('断线保留最后收到的名称和图标，编辑中也锁定，隐藏电脑开关', (tester) async {
    final (desk, computers, _) = await _open(tester);
    await tester.tapOn(find.text('改名和图标'));
    desk.send(
      const DeviceUpdated(
        device: Device(
          id: 'host',
          name: '卧室',
          icon: BuiltinIcon(name: 'laptop'),
        ),
      ),
    );
    await tester.waitFor(() => tester.widget<TextField>(find.byType(TextField)).controller!.text == '卧室');
    desk.cut();
    await tester.waitFor(() => computers.all.single.status != ConnectionStatus.open);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, '保存')).onPressed, isNull);
    await tester.tapOn(find.text('取消'));
    expect(find.text('卧室'), findsOneWidget);
    expect(find.textContaining('这台电脑离线'), findsOneWidget);
    expect(find.text('改名和图标'), findsNothing);
    expect(_row('使用系统代理'), findsNothing);
    expect(desk.commands.whereType<UpdateDevice>(), isEmpty);
    final saved = (await computers.vault.hosts()).single;
    expect(saved.name, '卧室');
    expect((saved.icon as BuiltinIcon).name, 'laptop');
  });

  testWidgets('读当前值不写设置，逐项修改，代批保留别处刚改的另一项', (tester) async {
    final (desk, _, settings) = await _open(tester);
    Switch toggle(String label) => tester.widget(find.descendant(of: _row(label), matching: find.byType(Switch)));
    expect(desk.commands.where((c) => c.toJson()['type'].toString().startsWith('Set')), isEmpty);
    Future<void> flip(String label, bool before) async {
      expect(toggle(label).value, before);
      await _tap(tester, find.text(label));
      await tester.waitFor(() => toggle(label).value != before && toggle(label).onChanged != null);
    }

    await flip('使用统一提问卡', true);
    expect(desk.commands.whereType<SetInstructionSettings>().single.toJson(), {
      'type': 'SetInstructionSettings',
      'questionCards': false,
    });
    await flip('使用系统代理', false);
    await flip('与其他 Agent 协作', false);
    expect(toggle('Domo 审批').value, isFalse);
    settings.approval = const AgentApproval(sessions: true, superAgent: true);
    await flip('普通对话的 Agent 审批', true);
    expect(settings.approval.superAgent, isTrue);
    await flip('Domo 审批', true);
    expect(settings.approval.sessions, isFalse);
    expect(desk.commands.whereType<SetAgentApproval>().length, 2);
    expect(desk.commands.whereType<SetGlobalDelegationTools>().single.enabled, isTrue);
    expect(desk.commands.whereType<SetProxySettings>().single.system, isTrue);
    await _tap(tester, _row('用到多少时整理'));
    expect(_option('73%'), findsOneWidget);
    await _tap(tester, _option('关闭'));
    await tester.waitFor(() => tester.widget<SettingRow>(_row('用到多少时整理')).value == '关闭');
    expect(desk.commands.whereType<SetContextSettings>().single.autoRefreshPercent, 100);
  });

  testWidgets('改完审批马上离开页面，仍然写到电脑', (tester) async {
    final (desk, _, settings) = await _open(tester);
    await tester.show(_row('普通对话的 Agent 审批'));
    await tester.ensureVisible(_row('普通对话的 Agent 审批'));
    await tester.pump();
    await tester.tap(_row('普通对话的 Agent 审批'));
    Navigator.of(tester.element(find.byType(ComputerOptions))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(ComputerOptions), findsNothing);
    await tester.waitFor(() => desk.commands.whereType<SetAgentApproval>().isNotEmpty);
    expect(settings.approval.sessions, isFalse);
  });

  testWidgets('选项弹层开着时重连，选完仍能保存；没连上时说明原因', (tester) async {
    final (desk, computers, _) = await _open(tester);
    final computer = computers.all.single;
    await _tap(tester, _row('用到多少时整理'));
    final reads = desk.commands.whereType<GetContextSettings>().length;
    final restore = desk.cut();
    await tester.waitFor(() => computer.status != ConnectionStatus.open);
    restore();
    await tester.waitFor(() => desk.commands.whereType<GetContextSettings>().length > reads);
    await _tap(tester, _option('关闭'));
    await tester.waitFor(() => desk.commands.whereType<SetContextSettings>().isNotEmpty);
    await tester.waitFor(() => tester.widget<SettingRow>(_row('用到多少时整理')).value == '关闭');
    await _tap(tester, _row('用到多少时整理'));
    desk.cut();
    await tester.waitFor(() => computer.status != ConnectionStatus.open);
    await tester.tap(_option('90%'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.descendant(of: find.byType(SnackBar), matching: find.textContaining('这台电脑离线')), findsOneWidget);
    expect(desk.commands.whereType<SetContextSettings>(), hasLength(1));
  });

  testWidgets('自动命名和输入建议独立写，模型用统一选择器，排除只能用自带结果的 Agent', (tester) async {
    final (desk, _, settings) = await _open(tester);
    expect(tester.widget<SettingRow>(_row('自动命名')).value, '关闭');
    expect(tester.widget<SettingRow>(_row('输入建议')).value, '自动');
    await _tap(tester, _row('自动命名'));
    await _tap(tester, _option('指定 Agent 和模型'));
    expect(find.text('只用它自己生成的'), findsNWidgets(3));
    expect(tester.widget<OptionRow>(_option('Grok')).option.onTap, isNull);
    await _tap(tester, _option('Codex'));
    await _tap(tester, _option('DEEP'));
    await tester.show(find.text('DEEP'));
    expect(settings.assist.title.runtimeId, 'codex');
    expect(desk.commands.whereType<SetAssistSettings>().single.suggestion, isNull);
    await _tap(tester, _row('输入建议'));
    await _tap(tester, _option('关闭'));
    await tester.waitFor(() => settings.assist.suggestion?.mode == AssistModelMode.off);
    expect(desk.commands.whereType<SetAssistSettings>().last.title, isNull);
    expect(settings.assist.title.model, 'deep');
  });

  testWidgets('保存拒绝后原值不变，显示原因，审批变为只读', (tester) async {
    final (_, computers, settings) = await _open(tester);
    settings.reject = true;
    await tester.tapOn(find.text('改名和图标'));
    await tester.enterText(find.byType(TextField), '写不进去');
    await tester.tapOn(find.text('保存'));
    await tester.show(find.textContaining('无写入权限'));
    expect(computers.all.single.host.name, '书房的 Mac');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '书房的 Mac');
    await tester.tapOn(find.text('取消'));
    await _tap(tester, _row('使用系统代理'));
    await tester.show(find.textContaining('无写入权限'));
    final proxy = tester.widget<Switch>(find.descendant(of: _row('使用系统代理'), matching: find.byType(Switch)));
    expect(proxy.value, isFalse);
    expect(proxy.onChanged, isNotNull);
    await _tap(tester, _row('普通对话的 Agent 审批'));
    await tester.show(find.text('当前连接没有权限修改，只能查看。'));
    expect(tester.widget<SettingRow>(_row('Domo 审批')).onTap, isNull);
  });

  testWidgets('320 宽两倍字号的英文设置和编辑弹层能完整操作', (tester) async {
    final (desk, _, _) = await _open(tester);
    tester.view.physicalSize = const Size(320, 700) * tester.view.devicePixelRatio;
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Name and icon'));
    expect(find.text('Computer name and icon'), findsOneWidget);
    await _tap(tester, find.text('Save'));
    expect(desk.commands.whereType<UpdateDevice>(), isEmpty);
    await _tap(tester, find.text('Input suggestions'));
    final choice = _option('Choose an agent and model');
    await tester.scrollUntilVisible(choice, 300, scrollable: find.byType(Scrollable).last);
    expect(choice, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('旧版电脑不列出不支持的项，也不试发需要协商的命令', (tester) async {
    final (desk, _, _) = await _open(tester, old: true);
    expect(find.text('改名和图标'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('自动辅助'), findsNothing);
    expect(find.text('用到多少时整理'), findsNothing);
    expect(
      desk.commands.where(
        (c) =>
            c is GetAgentApproval ||
            c is GetAssistSettings ||
            c is GetContextSettings ||
            c is GetInstructionSettings ||
            c is GetProxySettings,
      ),
      isEmpty,
    );
  });

  testWidgets('只有命名能力或缺少批量提问时，隐藏输入建议和提问卡', (tester) async {
    final (desk, _, _) = await _open(
      tester,
      features: const PeerFeatures(
        assistSettings: true,
        instructionSettings: true,
        questionCards: true,
        questionBatches: false,
      ),
    );
    await tester.show(find.text('自动命名'));
    expect(find.text('输入建议'), findsNothing);
    expect(find.text('使用统一提问卡'), findsNothing);
    expect(desk.commands.whereType<GetInstructionSettings>(), isEmpty);
  });
}
