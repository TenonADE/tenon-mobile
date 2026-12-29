import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/model_config.dart';
import 'package:tenon_mobile/state/new_task.dart';
import 'package:tenon_mobile/state/uploads.dart';
import 'package:tenon_mobile/ui/connection_notice.dart';
import 'package:tenon_mobile/ui/harness_mark.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_picker.dart';
import 'items.dart';
import 'line_icons.dart';

/// 上次在 [computer] 上用的 Agent 和配置。
void remember(Computer computer, String runtimeId, [Map<String, Object?> config = const {}]) =>
    computer.choices.remember(computer.host.id, runtimeId, SessionConfig.fromJson(config));

void main() {
  Future<FakeDesk> start(WidgetTester tester, {String name = '书房的 Mac'}) async => (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start(name: name);
  }))!..runtimes = [runtime('claude'), runtime('codex')];

  Future<Computers> launch(WidgetTester tester, List<FakeDesk> desks) async {
    tester.usePhone();
    final computers = await tester.pairWith(desks);
    await tester.pumpWidget(TenonApp(computers));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      for (final desk in desks) {
        await tester.runAsync(desk.host.close);
      }
    });
    await tester.waitFor(() => computers.all.every((computer) => computer.sessions != null));
    return computers;
  }

  Future<NewTask> open(WidgetTester tester, Computer computer) async {
    await tester.tapOn(find.byTooltip('新对话'));
    await tester.waitFor(() => computer.newTask.runtimes != null);
    return computer.newTask;
  }

  final sheet = find.byType(BottomSheet);
  Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));

  /// 从模型按钮打开选择页，再点标题打开 Agent 列表。
  Future<void> openAgents(WidgetTester tester, String model) async {
    await tester.tapOn(find.text(model));
    await tester.tapOn(find.text('换 Agent'));
  }

  /// 点选择页上面的空白处收起。
  Future<void> dismiss(WidgetTester tester) async {
    await tester.tapAt(const Offset(10, 60));
    await tester.pumpAndSettle();
  }

  Iterable<C> sent<C extends Command>(FakeDesk desk) => desk.commands.whereType<C>();

  testWidgets('发出消息才记住整套选择，下次新建自动填好，换 Agent 用它自己上次的', (tester) async {
    final desk = await start(tester);
    desk
      ..runtimes = [runtime('claude', planMode: true), runtime('codex')]
      ..answer = (request) => switch (request.command) {
        CreateSession() => Response(requestId: request.requestId, result: session('new')),
        SendTurn() => Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running)),
        _ => null,
      };
    final computers = await launch(tester, [desk]);
    final computer = computers.all.single;
    remember(computer, 'codex', {'modelId': 'big', 'permissionMode': 'full-access'});
    final task = await open(tester, computer);
    await tester.show(find.text('BIG'));
    expect(tester.widget<HarnessMark>(find.byType(HarnessMark)).name, 'codex');
    expect(find.text('完全访问'), findsOneWidget);
    // 只有一台电脑时不写是哪台。
    expect(find.text('书房的 Mac'), findsNothing);

    // 没用过的 Agent 从它的默认模型开始。
    task.pickRuntime('claude');
    expect(task.config.toJson(), {'modelId': 'small', 'permissionMode': 'auto'});
    final picked = {
      'modelId': 'deep',
      'options': {'effort': 'max', 'fast': true},
      'permissionMode': 'auto',
      'planMode': true,
    };
    task.configure(SessionConfig.fromJson(picked));
    // 换走又换回来，没发出的不算。
    task
      ..pickRuntime('codex')
      ..pickRuntime('claude');
    expect(task.config.toJson(), {'modelId': 'small', 'permissionMode': 'auto'});
    task.configure(SessionConfig.fromJson(picked));

    await tester.enterText(find.byType(TextField), ' 写周报 ');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty && find.byType(SessionPage).evaluate().isNotEmpty);
    expect(sent<CreateSession>(desk).single.toJson(), {
      'type': 'CreateSession',
      'projectId': 'p',
      'runtimeId': 'claude',
      'config': picked,
    });
    expect((sent<SendTurn>(desk).single.sessionId, sent<SendTurn>(desk).single.text), ('new', '写周报'));
    await tester.waitFor(() => computer.conversation('new').draft.text.isEmpty);
    expect(task.text.text, isEmpty);
    expect(task.runtime!.id, 'claude');
    expect(task.config.toJson(), picked);
    task.pickRuntime('codex');
    expect(task.config.toJson(), {'modelId': 'big', 'permissionMode': 'full-access'});

    // 重新打开 App 后还在。
    final reopened = (await tester.runAsync(Computers.load))!;
    expect(reopened.all.single.choices.runtimeOf(computer.host.id), 'claude');
    expect(reopened.all.single.choices.configOf(runtime('claude', planMode: true)).toJson(), picked);
    reopened.dispose();
  });

  testWidgets('自动批准随新对话带上，只用一次', (tester) async {
    final desk = await start(tester);
    desk
      ..runtimes = [runtime('claude')]
      ..answer = (request) => switch (request.command) {
        CreateSession() => Response(requestId: request.requestId, result: session('new')),
        SendTurn() => Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running)),
        _ => null,
      };
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    await tester.tapOn(find.text('自动'));
    expect(find.text('Agent 请你批准时自动同意，提问和退出计划模式仍等你回答。'), findsOneWidget);
    await tester.tapOn(find.byType(Switch));
    expect(task.unattended, isTrue);
    await dismiss(tester);
    expect(findLine(LineIcons.shieldChecks), findsOneWidget);
    await tester.enterText(find.byType(TextField), '写周报');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(sent<CreateSession>(desk).single.unattended, isTrue);
    expect(task.unattended, isFalse);
  });

  testWidgets('基础中继下新对话也能打开自动批准', (tester) async {
    final desk = await start(tester);
    desk
      ..relayTier = RelayTier.ordinary
      ..runtimes = [runtime('claude')];
    final computers = await launch(tester, [desk]);
    await open(tester, computers.all.single);
    await tester.tapOn(find.text('自动'));
    await tester.tapOn(find.byType(Switch));
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
  });

  testWidgets('新对话按选中的项目和 Agent 读取命令，选中填入，不列会话操作', (tester) async {
    final desk = await start(tester);
    desk.answer = (request) => request.command is ListCommands
        ? Response(
            requestId: request.requestId,
            result: const CommandList(
              commands: [InputCommand(source: .runtime, name: 'usage', text: '/usage')],
            ),
          )
        : null;
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    await tester.enterText(find.byType(TextField), '/');
    await tester.show(find.text('/usage'));
    final query = sent<ListCommands>(desk).last;
    expect(query.sessionId, isNull);
    expect(query.projectId, task.project!.id);
    expect(query.runtimeId, task.runtime!.id);
    expect(find.text('/new'), findsNothing);
    expect(find.text('/stop'), findsNothing);
    await tester.tapOn(find.text('/usage'));
    expect(task.text.text, '/usage ');
    expect(sent<CreateSession>(desk), isEmpty);
  });

  testWidgets('外接键盘按 ⌘ 或 Ctrl 加 Enter 和点发送一样，空内容和拼音没选定时不建，长按只建一次', (tester) async {
    for (final key in [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.controlLeft]) {
      final desk = await start(tester);
      desk.answer = (request) => switch (request.command) {
        CreateSession() => Response(
          requestId: request.requestId,
          result: session('new', title: '新的一件'),
        ),
        SendTurn() => Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running)),
        _ => null,
      };
      final computers = await launch(tester, [desk]);
      await open(tester, computers.all.single);
      final input = find.byType(TextField);
      await tester.showKeyboard(input);
      expect(await tester.pressEnter(modifier: key), isTrue);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'zuo',
          selection: TextSelection.collapsed(offset: 3),
          composing: TextRange(start: 0, end: 3),
        ),
      );
      await tester.pump();
      expect(await tester.pressEnter(modifier: key), isTrue);
      await tester.enterText(input, '做一件事');
      await tester.pump();
      expect(await tester.pressEnter(modifier: LogicalKeyboardKey.shiftLeft), isFalse);
      expect(sent<CreateSession>(desk), isEmpty);

      expect(await tester.pressEnter(modifier: key, repeats: 3), isTrue);
      await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(sent<CreateSession>(desk), hasLength(1));
      expect(sent<SendTurn>(desk).single.text, '做一件事');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('从分组的菜单新建，沿用那里的电脑和项目，建好后加入分组', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    Session member(String id) => session(
      id,
      title: id,
      more: {
        'group': {'id': 'g', 'name': '出差', 'updatedAt': 1},
      },
    );
    other
      ..projects = [
        const Project(id: 'first', deviceId: 'host', name: 'first', path: '/first'),
        const Project(id: 'p', deviceId: 'host', name: 'travel', path: '/p'),
      ]
      ..sessions = [member('a'), member('b')]
      ..answer = (request) => switch (request.command) {
        CreateSession() || UpdateSession() => Response(requestId: request.requestId, result: session('new')),
        SendTurn() => Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running)),
        _ => null,
      };
    final computers = await launch(tester, [desk, other]);
    await tester.show(find.text('出差'));
    await tester.longPress(find.text('出差'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapOn(find.text('在分组里新建对话'));
    await tester.waitFor(() => computers.all.last.newTask.runtimes != null);
    await tester.enterText(find.byType(TextField), '订酒店');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<UpdateSession>(other).isNotEmpty);
    expect(sent<CreateSession>(other).single.projectId, 'p');
    expect(sent<UpdateSession>(other).single.toJson(), {
      'type': 'UpdateSession',
      'sessionId': 'new',
      'group': {'id': 'g', 'name': '出差'},
    });
    expect(sent<CreateSession>(desk), isEmpty);
  });

  testWidgets('从分组新建时换到别的项目，写明不会加入，建好后也不加', (tester) async {
    final desk = await start(tester);
    desk
      ..projects = const [
        Project(id: 'p', deviceId: 'host', name: 'travel', path: '/p'),
        Project(id: 'q', deviceId: 'host', name: 'home', path: '/q'),
      ]
      ..sessions = [
        session(
          'a',
          title: '订机票',
          more: {
            'group': {'id': 'g', 'name': '出差', 'updatedAt': 1},
          },
        ),
      ]
      ..answer = (request) => switch (request.command) {
        CreateSession() => Response(requestId: request.requestId, result: session('new')),
        SendTurn() => Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running)),
        _ => null,
      };
    final computers = await launch(tester, [desk]);
    await tester.show(find.text('出差'));
    await tester.longPress(find.text('出差'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapOn(find.text('在分组里新建对话'));
    await tester.waitFor(() => computers.all.single.newTask.runtimes != null);
    expect(find.text('建好后加入“出差”分组'), findsOneWidget);
    await tester.tapOn(find.text('travel'));
    await tester.tapOn(find.text('home'));
    expect(find.textContaining('不会加入“出差”分组'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '买菜');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(sent<CreateSession>(desk).single.projectId, 'q');
    expect(sent<UpdateSession>(desk), isEmpty);
  });

  testWidgets('英文标签不在单词中间折行，放大字体和粗体文字时也一样', (tester) async {
    final desk = await start(tester);
    final computers = await launch(tester, [desk]);
    remember(computers.all.single, 'claude', {'modelId': 'deep'});
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pump();
    await tester.tapOn(find.byTooltip('New chat'));
    await tester.waitFor(() => computers.all.single.newTask.runtimes != null);
    await tester.tapOn(find.text('DEEP'));

    for (final (scale, bold) in [(1.0, false), (1.0, true), (1.5, false), (2.0, true)]) {
      tester.platformDispatcher
        ..textScaleFactorTestValue = scale
        ..accessibilityFeaturesTestValue = FakeAccessibilityFeatures(boldText: bold);
      await tester.pumpAndSettle();
      for (final label in ['Thinking depth', 'Fast mode']) {
        final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
        for (final word in RegExp(r'\w+').allMatches(label)) {
          final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: word.start, extentOffset: word.end));
          expect(boxes.map((box) => box.top).toSet(), hasLength(1), reason: '$label $scale $bold');
        }
      }
    }
  });

  testWidgets('始终选中具体模型，深度用滑杆选，换模型时保留两边都有的取值', (tester) async {
    final desk = await start(tester);
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    await tester.show(find.text('SMALL'));
    expect(find.text('思考深度'), findsNothing);

    await tester.tapOn(find.text('SMALL'));
    expect(find.textContaining('默认（'), findsNothing);
    await tester.tapOn(inSheet('DEEP'));
    // 这个模型没说默认的深度，也没有中间一档，从第一档开始。
    expect(inSheet('Low'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).max, 2);
    await tester.tapOn(find.byType(Slider));
    expect(inSheet('High'), findsOneWidget);
    await tester.tapOn(find.byType(Switch));
    expect(task.config.toJson(), {
      'modelId': 'deep',
      'options': {'effort': 'high', 'fast': true},
      'permissionMode': 'auto',
    });

    await tester.tapOn(inSheet('WIDE'));
    expect(find.text('快速模式'), findsNothing);
    expect(task.config.toJson(), {
      'modelId': 'wide',
      'options': {'effort': 'high'},
      'permissionMode': 'auto',
    });
    task.configure(const SessionConfig(modelId: 'wide', options: {'effort': 'max'}));
    expect(task.config.options, {'effort': 'low'});
  });

  testWidgets('不设上限的一档单独是按钮，再点一次回到滑杆', (tester) async {
    final desk = await start(tester);
    final json = runtime('claude').toJson();
    desk.runtimes = [
      Runtime.fromJson({
        ...json,
        'defaultModelId': 'long',
        'models': [
          {
            'id': 'long',
            'label': 'LONG',
            'optionDescriptors': [
              {
                'type': 'select',
                'id': 'effort',
                'label': 'Effort',
                'defaultValue': 'medium',
                'options': [
                  for (final id in ['low', 'medium', 'persistent']) {'id': id, 'label': id},
                ],
              },
            ],
          },
        ],
      }),
    ];
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    await tester.tapOn(find.text('LONG'));
    expect(inSheet('Medium'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).max, 1);
    await tester.tapOn(find.byTooltip('不设上限'));
    expect(task.config.options, {'effort': 'persistent'});
    await tester.tapOn(find.byTooltip('不设上限'));
    expect(task.config.options, {'effort': 'medium'});
  });

  testWidgets('勾过常用的模型排在外面，其余收进其他模型，正在用的始终看得到', (tester) async {
    final desk = await start(tester);
    desk.runtimes = [
      Runtime.fromJson({
        ...runtime('claude').toJson(),
        'favoriteModelIds': ['big'],
      }),
    ];
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    await tester.tapOn(find.text('SMALL'));
    expect(inSheet('SMALL'), findsOneWidget);
    expect(inSheet('BIG'), findsOneWidget);
    expect(inSheet('DEEP'), findsNothing);
    await tester.tapOn(inSheet('其他模型（2）'));
    await tester.tapOn(inSheet('WIDE'));
    expect(task.config.modelId, 'wide');
  });

  testWidgets('上次的模型或取值已经没有时用默认的，其余照旧', (tester) async {
    final desk = await start(tester);
    final computers = await launch(tester, [desk]);
    final computer = computers.all.single;
    remember(computer, 'claude', {
      'modelId': 'gone',
      'options': {'effort': 'max'},
      'permissionMode': 'approval-required',
      'planMode': true,
    });
    final task = await open(tester, computer);
    // 这个 Agent 不支持计划模式。
    expect(task.config.toJson(), {'modelId': 'small', 'permissionMode': 'approval-required'});
    remember(computer, 'claude', {
      'modelId': 'deep',
      'options': {'effort': 'max', 'fast': 'gone', 'other': true},
    });
    expect(task.config.toJson(), {
      'modelId': 'deep',
      'options': {'effort': 'max'},
      'permissionMode': 'auto',
    });
  });

  testWidgets('计划模式和权限一起选，保留原来的权限；不支持的 Agent 不列出', (tester) async {
    final desk = await start(tester);
    desk.runtimes = [runtime('claude', planMode: true), runtime('codex')];
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    task.configure(withMode(task.config, PermissionMode.auto));
    await tester.pump();
    await tester.tapOn(find.text('自动'));
    await tester.tapOn(find.text('仅计划'));
    expect(task.config.toJson(), {'modelId': 'small', 'permissionMode': 'auto', 'planMode': true});
    await tester.tapOn(find.text('仅计划'));
    expect(find.text('先给方案，你同意后再动手'), findsOneWidget);
    await tester.tapOn(find.text('编辑前询问'));
    expect(task.config.toJson(), {'modelId': 'small', 'permissionMode': 'approval-required'});

    task.pickRuntime('codex');
    await tester.pump();
    await tester.tapOn(find.text('自动'));
    expect(find.text('完全访问'), findsOneWidget);
    expect(find.text('仅计划'), findsNothing);
  });

  testWidgets('没选过权限时显示具体一档，没有可跟随的选项', (tester) async {
    final desk = await start(tester);
    desk.runtimes = [
      runtime('claude', defaultMode: null),
      runtime('ask', modes: ['approval-required', 'full-access'], defaultMode: 'full-access'),
      runtime('pi', modes: ['full-access'], defaultMode: null),
      runtime('cursor', modes: [], defaultMode: null),
    ];
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    expect(task.config.permissionMode, PermissionMode.auto);
    await tester.tapOn(find.text('自动'));
    expect(find.textContaining('跟随'), findsNothing);
    await tester.tapAt(const Offset(10, 60));
    await tester.pumpAndSettle();
    for (final (id, mode) in [
      ('ask', PermissionMode.approvalRequired),
      ('pi', PermissionMode.fullAccess),
      ('cursor', null),
    ]) {
      task.pickRuntime(id);
      expect(task.config.permissionMode, mode);
    }
  });

  testWidgets('不可用的 Agent 说明原因，不能选', (tester) async {
    final desk = await start(tester);
    desk.runtimes = [
      runtime('claude', status: 'not-installed'),
      runtime('codex', status: 'not-logged-in'),
      runtime('pi', modes: ['full-access'], defaultMode: 'full-access'),
    ];
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    desk.answer = (request) => switch (request.command) {
      RefreshRuntime(:final runtimeId) => Response(
        requestId: request.requestId,
        result: desk.runtimes.firstWhere((item) => item.id == runtimeId),
      ),
      _ => null,
    };
    await openAgents(tester, 'SMALL');
    expect(find.text('电脑上没有安装这个 Agent'), findsOneWidget);
    expect(find.textContaining('没有登录或登录已失效'), findsOneWidget);
    await tester.tap(find.text('Claude'));
    await tester.tap(find.text('Codex'));
    expect(task.runtime!.id, 'pi');
  });

  testWidgets('上次用的 Agent 还在检测时等它的结果，点开列表时重新检测不能用的', (tester) async {
    final desk = await start(tester);
    void Function()? finish;
    desk
      ..runtimes = [
        runtime('claude'),
        runtime('codex', status: 'discovering'),
        runtime('grok', status: 'not-logged-in'),
      ]
      ..answer = (request) {
        if (request.command case RefreshRuntime(:final runtimeId)) {
          void reply() => desk.send(Response(requestId: request.requestId, result: runtime(runtimeId)));
          if (runtimeId == 'grok') return Response(requestId: request.requestId, result: runtime('grok'));
          finish = reply;
          return const Pong();
        }
        return null;
      };
    final computers = await launch(tester, [desk]);
    remember(computers.all.single, 'codex');
    final task = await open(tester, computers.all.single);
    await tester.waitFor(() => finish != null);
    expect(task.runtime, isNull);
    expect(find.text('正在读取…'), findsOneWidget);
    expect(sent<RefreshRuntime>(desk), hasLength(1));
    finish!();
    await tester.show(find.text('SMALL'));

    desk.runtimes = [runtime('codex'), runtime('grok', status: 'not-logged-in')];
    await openAgents(tester, 'SMALL');
    await tester.waitFor(() => task.runtimes!.every(NewTask.usable));
    await tester.tapOn(find.text('Grok'));
    expect(task.runtime!.id, 'grok');
  });

  testWidgets('建好但没发出去时进入会话，文字留在输入框，再发不会重复建', (tester) async {
    final desk = await start(tester);
    desk.answer = (request) => switch (request.command) {
      CreateSession() => Response(requestId: request.requestId, result: session('new')),
      SendTurn() => Error(
        requestId: request.requestId,
        error: const CommandError(code: 'InternalError', message: 'Request failed'),
      ),
      _ => null,
    };
    final computers = await launch(tester, [desk]);
    await open(tester, computers.all.single);
    await tester.enterText(find.byType(TextField), '写周报');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.show(find.textContaining('没有发出去'));
    expect(find.text('写周报'), findsOneWidget);
    await tester.waitFor(() => computers.all.single.conversation('new').canSend);
    // 等页面切换的动画放完。
    await tester.pump(const Duration(seconds: 1));
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).length == 2);
    expect(sent<CreateSession>(desk), hasLength(1));
  });

  testWidgets('新建途中断线，连上后用同一个请求核对，再发出第一句话', (tester) async {
    final desk = await start(tester);
    final ids = <String>[];
    desk.answer = (request) {
      if (request.command is! CreateSession) return null;
      ids.add(request.requestId);
      // 第一次建好了，但回复没送到。
      if (ids.length > 1) return Response(requestId: request.requestId, result: session('new'));
      Future.microtask(desk.host.sockets.last.close);
      return const Pong();
    };
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    await tester.enterText(find.byType(TextField), '写周报');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(ids, hasLength(2));
    expect(ids.toSet(), hasLength(1));
    expect(task.starting, isNull);
    await tester.show(find.byType(SessionPage));
  });

  testWidgets('开着自动批准新建时断线，换到基础中继也能核对，只建一次', (tester) async {
    final desk = await start(tester);
    final ids = <String>[];
    desk
      ..runtimes = [runtime('claude')]
      ..answer = (request) {
        if (request.command is! CreateSession) return null;
        ids.add(request.requestId);
        if (ids.length > 1) return Response(requestId: request.requestId, result: session('new'));
        desk.relayTier = RelayTier.ordinary;
        Future.microtask(desk.host.sockets.last.close);
        return const Pong();
      };
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    task.unattended = true;
    await tester.enterText(find.byType(TextField), '写周报');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(ids, hasLength(2));
    expect(ids.toSet(), hasLength(1));
    await tester.show(find.byType(SessionPage));
  });

  testWidgets('没建成时留在新建页，文字还在，并说明原因', (tester) async {
    final desk = await start(tester);
    desk.answer = (request) => request.command is CreateSession
        ? Error(
            requestId: request.requestId,
            error: const CommandError(code: 'RuntimeNotLoggedIn', message: ''),
          )
        : null;
    final computers = await launch(tester, [desk]);
    await open(tester, computers.all.single);
    await tester.enterText(find.byType(TextField), '写周报');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.show(find.textContaining('新建失败：没有登录'));
    expect(find.text('写周报'), findsOneWidget);
    expect(sent<SendTurn>(desk), isEmpty);
  });

  testWidgets('多台电脑时可以换，连不上的不能选，写好的话一起带过去', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    final offline = await start(tester, name: '公司的 Mac');
    final computers = await launch(tester, [desk, other, offline]);
    await tester.runAsync(() async {
      await offline.host.close();
      await offline.host.sockets.last.close();
    });
    await tester.waitFor(() => !computers.all.last.healthy);
    await open(tester, computers.all.first);
    await tester.enterText(find.byType(TextField), '写周报');
    computers.all[0].newTask.unattended = true;
    await tester.tapOn(find.text('书房的 Mac'));
    expect(find.text('连接断开了，正在重连…'), findsOneWidget);
    await tester.tap(find.text('公司的 Mac'));
    await tester.pump();
    await tester.tapOn(find.text('客厅的 Mac'));
    expect(computers.all[1].newTask.text.text, '写周报');
    expect(computers.all[0].newTask.text.text, isEmpty);
    // 自动批准跟着这句话走，不留在原来的电脑上。
    expect(computers.all[1].newTask.unattended, isTrue);
    expect(computers.all[0].newTask.unattended, isFalse);
  });

  testWidgets('照片在建好对话前就传，随第一条消息发出；换电脑时跟着走，在那边重新传', (tester) async {
    FilePickerPlatform.instance = FakePicker(pixel);
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    other.answer = (request) => switch (request.command) {
      CreateSession() => Response(requestId: request.requestId, result: session('new')),
      SendTurn() => Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running)),
      _ => null,
    };
    final computers = await launch(tester, [desk, other]);
    final [from, to] = [for (final computer in computers.all) computer.newTask];
    await open(tester, computers.all.first);
    await tester.tapOn(find.byTooltip('添加'));
    await tester.tapOn(find.text('照片'));
    await tester.waitFor(() => from.uploads.files.isNotEmpty && from.uploads.ready);
    expect(sent<UploadAttachment>(desk), isNotEmpty);
    expect(sent<CreateSession>(desk), isEmpty);

    await tester.tapOn(find.text('书房的 Mac'));
    await tester.tapOn(inSheet('客厅的 Mac'));
    expect(from.uploads.files, isEmpty);
    await tester.waitFor(() => to.ready);
    final id = to.uploads.files.single.id;
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<SendTurn>(other).isNotEmpty);
    expect(sent<SendTurn>(other).single.text, '');
    expect(sent<SendTurn>(other).single.attachments, [id]);
    expect(to.uploads.files, isEmpty);
    await tester.waitFor(() => computers.all.last.conversation('new').uploads.files.isEmpty);
  });

  testWidgets('建好但没发出去时，照片也留在会话的输入框', (tester) async {
    final desk = await start(tester);
    desk.answer = (request) => switch (request.command) {
      CreateSession() => Response(requestId: request.requestId, result: session('new')),
      SendTurn() => Error(
        requestId: request.requestId,
        error: const CommandError(code: 'InternalError', message: 'Request failed'),
      ),
      _ => null,
    };
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    task.uploads.add(UploadFile('说明.md', pixel));
    await tester.waitFor(() => task.ready);
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    await tester.show(find.textContaining('没有发出去'));
    expect(find.text('说明.md'), findsOneWidget);
    expect(task.uploads.files, isEmpty);
  });

  testWidgets('可以选“无项目”，电脑上没有项目时说明怎么办', (tester) async {
    final desk = await start(tester);
    desk
      ..projects = []
      ..answer = (request) => switch (request.command) {
        CreateSession() => Response(requestId: request.requestId, result: session('new')),
        SendTurn() => Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running)),
        _ => null,
      };
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    await tester.show(find.textContaining('还没有项目'));
    await tester.enterText(find.byType(TextField), '聊聊');
    await tester.pump();
    expect(task.ready, isFalse);
    await tester.tapOn(find.text('选择项目'));
    await tester.tapOn(find.text('无项目'));
    expect(find.textContaining('还没有项目'), findsNothing);
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<CreateSession>(desk).isNotEmpty);
    expect(sent<CreateSession>(desk).single.projectId, isNull);
  });

  testWidgets('新对话的模型页能选项目电脑提供的远端 Agent', (tester) async {
    final desk = await start(tester);
    desk.settings = const PeerFeatures(remoteRun: true);
    desk.answer = (req) => req.command is ListRemoteRuntimes
        ? Response(
            requestId: req.requestId,
            result: RemoteRuntimes(
              runtimes: [
                RemoteRuntime(
                  peerId: 'peer',
                  name: '工作站',
                  runtime: runtime('codex'),
                  remoteExecution: true,
                  remoteExecutionEnabled: true,
                  access: .full,
                ),
              ],
            ),
          )
        : null;
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    await openAgents(tester, 'SMALL');
    await tester.tapOn(find.text('工作站 · Codex'));
    expect(task.remote?.peerId, 'peer');
    await dismiss(tester);
    final model = find.text('SMALL · 工作站');
    expect(model, findsOneWidget);
    task.text.text = '继续';
    final restore = desk.cut();
    await tester.waitFor(() => computers.all.single.buffering);
    expect(model, findsOneWidget);
    expect(task.ready, isFalse);
    desk.answer = (request) => request.command is ListRemoteRuntimes ? const Pong() : null;
    restore();
    await tester.waitFor(() => computers.all.single.live);
    expect(model, findsOneWidget);
    expect(find.textContaining('暂时不可用'), findsNothing);
    expect(task.ready, isFalse);
  });

  testWidgets('没有能用的 Agent 时提供安装链接，登录命令可以复制', (tester) async {
    final desk = await start(tester);
    desk.runtimes = [runtime('claude', status: 'not-installed'), runtime('codex', status: 'not-logged-in')];
    final computers = await launch(tester, [desk]);
    await open(tester, computers.all.single);
    await tester.show(find.text('怎么安装'));
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.tapOn(find.byTooltip('复制 codex login'));
    expect(copied, 'codex login');
    expect(find.text('重新检测'), findsOneWidget);
  });

  testWidgets('没有能用的 Agent 时写明，点开看原因', (tester) async {
    final desk = await start(tester);
    desk.runtimes = [runtime('claude', status: 'not-installed')];
    final computers = await launch(tester, [desk]);
    await open(tester, computers.all.single);
    await tester.tapOn(find.text('这台电脑上没有能用的 Agent，点开看原因。'));
    expect(find.text('电脑上没有安装这个 Agent'), findsOneWidget);
  });

  testWidgets('小屏、键盘、断线提示和英文大字号都不溢出，提示完整，按钮点得到', (tester) async {
    final desk = await start(tester, name: 'A very long computer name in the study');
    final other = await start(tester, name: '客厅的 Mac');
    desk.projects = const [Project(id: 'p', deviceId: 'host', name: 'a-project-with-a-very-long-name', path: '/p')];
    final computers = await launch(tester, [desk, other]);
    final task = await open(tester, computers.all.first);
    expect(find.byType(Slider), findsNothing);
    await tester.enterText(find.byType(TextField), '一行\n两行\n三行\n四行\n五行\n六行');
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    Future<void> check(Size size, {double keyboard = 0, double scale = 1, String language = 'zh'}) async {
      final reason = '$size $keyboard $scale $language';
      tester.view
        ..physicalSize = size * 3
        ..padding = const FakeViewPadding(top: 20 * 3)
        ..viewInsets = FakeViewPadding(bottom: keyboard * 3);
      tester.platformDispatcher
        ..localesTestValue = [Locale(language)]
        ..textScaleFactorTestValue = scale;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: reason);
      final en = language == 'en';
      for (final label in [en ? 'Back' : '返回', en ? 'Add' : '添加', en ? 'Send' : '发送']) {
        final button = find.byTooltip(label);
        expect(button.hitTestable(), findsOneWidget, reason: '$label $reason');
        expect(tester.getRect(button).bottom, lessThanOrEqualTo(size.height - keyboard), reason: '$label $reason');
      }
    }

    for (final keyboard in [0.0, 253.0]) {
      for (final (scale, language) in [(1.0, 'zh'), (1.0, 'en'), (2.0, 'en')]) {
        await check(const Size(320, 568), keyboard: keyboard, scale: scale, language: language);
      }
    }
    await check(const Size(844, 390), keyboard: 200);
    await check(const Size(320, 568));
    expect(task.ready, isTrue);

    // 断线提示整条都在返回按钮下面。
    await tester.enterText(find.byType(TextField), '写周报');
    desk.cut();
    await tester.waitOffline();
    await tester.waitFor(() => find.byType(ConnectionNotice).evaluate().isNotEmpty);
    await check(const Size(320, 568), keyboard: 253);
    final notice = tester.getRect(find.byType(ConnectionNotice));
    expect(notice.top, greaterThanOrEqualTo(tester.getRect(find.byTooltip('返回')).bottom));
    expect(notice.bottom, lessThanOrEqualTo(tester.getRect(find.byType(TextField)).top));
  });
}
