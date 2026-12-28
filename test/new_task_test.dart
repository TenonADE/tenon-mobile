import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/model_config.dart';
import 'package:tenon_mobile/state/new_task.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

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
    await tester.show(find.text('Codex'));
    expect(find.text('BIG'), findsOneWidget);
    expect(find.text('完全访问'), findsOneWidget);
    expect(find.text('电脑'), findsNothing);

    // 没用过的 Agent 从它的默认模型开始。
    task.pickRuntime('claude');
    expect(task.config.toJson(), {'modelId': 'small'});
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
    expect(task.config.toJson(), {'modelId': 'small'});
    task.configure(SessionConfig.fromJson(picked));

    await tester.enterText(find.byType(TextField), ' 写周报 ');
    await tester.pump();
    await tester.tapOn(find.text('开始'));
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
    await tester.tapOn(find.byType(Switch));
    expect(task.unattended, isTrue);
    await tester.enterText(find.byType(TextField), '写周报');
    await tester.pump();
    await tester.tapOn(find.text('开始'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(sent<CreateSession>(desk).single.unattended, isTrue);
    expect(task.unattended, isFalse);
  });

  testWidgets('基础中继下新对话打不开自动批准', (tester) async {
    final desk = await start(tester);
    desk
      ..relayTier = RelayTier.ordinary
      ..runtimes = [runtime('claude')];
    final computers = await launch(tester, [desk]);
    await open(tester, computers.all.single);
    await tester.show(find.byType(Switch));
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
  });

  testWidgets('外接键盘按 ⌘ 或 Ctrl 加 Enter 和点“开始”一样，空内容和拼音没选定时不建，长按只建一次', (tester) async {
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
      expect(await tester.pressEnter(), isFalse);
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
    await tester.tapOn(find.text('开始'));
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
    await tester.tapOn(find.text('开始'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(sent<CreateSession>(desk).single.projectId, 'q');
    expect(sent<UpdateSession>(desk), isEmpty);
  });

  testWidgets('英文标签不在单词中间折行，各行的值左对齐，放大字体和粗体文字时也一样', (tester) async {
    final desk = await start(tester);
    final computers = await launch(tester, [desk]);
    remember(computers.all.single, 'claude', {'modelId': 'deep'});
    tester.platformDispatcher.localesTestValue = const [Locale('en')];
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pump();
    await tester.tapOn(find.byTooltip('New chat'));
    await tester.waitFor(() => computers.all.single.newTask.runtimes != null);

    for (final (scale, bold) in [(1.0, false), (1.0, true), (1.5, false), (2.0, true)]) {
      tester.platformDispatcher
        ..textScaleFactorTestValue = scale
        ..accessibilityFeaturesTestValue = FakeAccessibilityFeatures(boldText: bold);
      await tester.pumpAndSettle();
      for (final label in ['Project', 'Agent', 'Model', 'Thinking depth', 'Permission']) {
        final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
        for (final word in RegExp(r'\w+').allMatches(label)) {
          final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: word.start, extentOffset: word.end));
          expect(boxes.map((box) => box.top).toSet(), hasLength(1), reason: '$label $scale $bold');
        }
      }
      final lefts = {
        for (final value in ['Claude', 'DEEP', 'Accept edits']) tester.getTopLeft(find.text(value)).dx,
      };
      expect(lefts, hasLength(1));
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
    await tester.tapOn(find.text('DEEP'));
    // 这个模型没说默认的深度，也没有中间一档，从第一档开始。
    expect(find.text('Low'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).max, 2);
    await tester.tapOn(find.byType(Slider));
    expect(find.text('High'), findsOneWidget);
    // 模型自己的开关在前，最后一个是自动批准。
    await tester.tapOn(find.byType(Switch).first);
    expect(task.config.toJson(), {
      'modelId': 'deep',
      'options': {'effort': 'high', 'fast': true},
    });

    await tester.tapOn(find.text('DEEP'));
    await tester.tapOn(find.text('WIDE'));
    expect(find.text('快速模式'), findsNothing);
    expect(task.config.toJson(), {
      'modelId': 'wide',
      'options': {'effort': 'high'},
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
    await tester.show(find.text('Medium'));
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
    final sheet = find.byType(BottomSheet);
    Finder row(String text) => find.descendant(of: sheet, matching: find.text(text));
    expect(row('SMALL'), findsOneWidget);
    expect(row('BIG'), findsOneWidget);
    expect(row('DEEP'), findsNothing);
    await tester.tapOn(row('其他模型（2）'));
    await tester.tapOn(row('WIDE'));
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
    expect(find.text('先给方案，你同意后再动手'), findsOneWidget);
    await tester.tapOn(find.text('仅计划'));
    await tester.tapOn(find.text('编辑前询问'));
    expect(task.config.toJson(), {'modelId': 'small', 'permissionMode': 'approval-required'});

    task.pickRuntime('codex');
    await tester.pump();
    await tester.tapOn(find.text('接受编辑'));
    expect(find.text('完全访问'), findsOneWidget);
    expect(find.text('仅计划'), findsNothing);
  });

  testWidgets('不知道默认权限时写明沿用电脑上的设置', (tester) async {
    final desk = await start(tester);
    desk.runtimes = [runtime('claude', defaultMode: null)];
    final computers = await launch(tester, [desk]);
    await open(tester, computers.all.single);
    await tester.show(find.text('沿用你在电脑上给这个 Agent 设好的方式'));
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
    await tester.tapOn(find.text('Pi'));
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
    await tester.show(find.text('Codex'));

    desk.runtimes = [runtime('codex'), runtime('grok', status: 'not-logged-in')];
    await tester.tapOn(find.text('Codex'));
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
    await tester.tapOn(find.text('开始'));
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
    await tester.tapOn(find.text('开始'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty);
    expect(ids, hasLength(2));
    expect(ids.toSet(), hasLength(1));
    expect(task.starting, isNull);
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
    await tester.tapOn(find.text('开始'));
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
}
