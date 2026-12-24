import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/new_task.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

Runtime runtime(
  String id, {
  String? harness,
  String? status,
  List<String> modes = const ['approval-required', 'auto-accept-edits', 'auto', 'full-access'],
  String? defaultMode = 'auto-accept-edits',
}) => Runtime.fromJson({
  'type': 'Runtime',
  'id': id,
  'deviceId': 'host',
  'harness': harness ?? id,
  'accountId': 'default',
  'discoveryStatus': ?status,
  'defaultModelId': 'small',
  'models': [
    for (final model in ['small', 'big']) {'id': model, 'label': model.toUpperCase(), 'optionDescriptors': <Object>[]},
  ],
  'capabilities': {
    for (final name in [
      'resume',
      'steer',
      'sessionMcp',
      'disableBuiltinTools',
      'nativeRemoteExec',
      'permissionRequest',
      'subSessions',
      'usageReport',
      'reasoning',
      'plan',
      'planMode',
      'subagents',
      'fork',
      'contextCompaction',
      'imageInput',
    ])
      name: false,
    'permissionModes': modes,
    'defaultPermissionMode': ?defaultMode,
  },
});

/// 项目 `p` 里的一个任务。
Session past(String id, int createdAt, {String runtimeId = 'claude', Map<String, Object?>? config, Object? from}) =>
    Session.fromJson({
      ...session(id).toJson(),
      'runtimeId': runtimeId,
      'createdAt': createdAt,
      'config': config ?? <String, Object?>{},
      'delegatedFrom': ?from,
    });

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
    await tester.tapOn(find.byTooltip('新任务'));
    await tester.waitFor(() => computer.newTask.runtimes != null);
    return computer.newTask;
  }

  Iterable<C> sent<C extends Command>(FakeDesk desk) => desk.commands.whereType<C>();

  testWidgets('默认沿用项目上次的助手和模型，建好后发出第一句话并进入会话', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [
        past('old', 1, runtimeId: 'claude'),
        past('last', 2, runtimeId: 'codex', config: {'modelId': 'big', 'permissionMode': 'approval-required'}),
        // 助手派出的任务不算用户的选择。
        past('sub', 3, from: {'sessionId': 'old', 'delegationId': 'd'}),
      ]
      ..answer = (request) => switch (request.command) {
        CreateSession() => Response(requestId: request.requestId, result: session('new')),
        SendTurn() => Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running)),
        _ => null,
      };
    final computers = await launch(tester, [desk]);
    await open(tester, computers.all.single);
    await tester.show(find.text('Codex'));
    expect(find.text('BIG'), findsOneWidget);
    expect(find.text('需要审批'), findsOneWidget);
    expect(find.text('电脑'), findsNothing);

    await tester.enterText(find.byType(TextField), ' 写周报 ');
    await tester.pump();
    await tester.tapOn(find.text('开始'));
    await tester.waitFor(() => sent<SendTurn>(desk).isNotEmpty && find.byType(SessionPage).evaluate().isNotEmpty);
    expect(sent<CreateSession>(desk).single.toJson(), {
      'type': 'CreateSession',
      'projectId': 'p',
      'runtimeId': 'codex',
      'config': {'modelId': 'big', 'permissionMode': 'approval-required'},
    });
    expect((sent<SendTurn>(desk).single.sessionId, sent<SendTurn>(desk).single.text), ('new', '写周报'));
    await tester.waitFor(() => computers.all.single.conversation('new').draft.text.isEmpty);
    expect(computers.all.single.newTask.text.text, isEmpty);
  });

  testWidgets('上次用了比默认更高的权限时回到默认，要用得重新选', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [
        past('last', 1, config: {'permissionMode': 'full-access'}),
      ]
      ..answer = (request) =>
          request.command is CreateSession ? Response(requestId: request.requestId, result: session('new')) : null;
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    await tester.show(find.text('自动接受编辑'));
    expect(task.config.toJson(), isEmpty);

    await tester.tapOn(find.text('自动接受编辑'));
    expect(find.text('改文件、运行任何命令都直接做，不再问你'), findsOneWidget);
    await tester.tapOn(find.text('完全访问'));
    expect(task.config.permissionMode, PermissionMode.fullAccess);
    // 换助手后不带过去。
    task.pickRuntime('codex');
    expect(task.config.toJson(), isEmpty);
  });

  testWidgets('不知道默认权限时，不沿用上次放开的权限', (tester) async {
    final desk = await start(tester);
    desk
      ..runtimes = [runtime('claude', defaultMode: null)]
      ..sessions = [
        past('last', 1, config: {'permissionMode': 'auto'}),
      ];
    final computers = await launch(tester, [desk]);
    final task = await open(tester, computers.all.single);
    expect(task.config.toJson(), isEmpty);
    await tester.show(find.text('沿用你在电脑上给这个助手设好的方式'));
  });

  testWidgets('不可用的助手说明原因，不能选', (tester) async {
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
    expect(find.text('电脑上没有安装这个助手'), findsOneWidget);
    expect(find.textContaining('没有登录或登录已失效'), findsOneWidget);
    await tester.tap(find.text('Claude'));
    await tester.tap(find.text('Codex'));
    expect(task.runtime!.id, 'pi');
  });

  testWidgets('上次用的助手还在检测时等它的结果，点开列表时重新检测不能用的', (tester) async {
    final desk = await start(tester);
    void Function()? finish;
    desk
      ..runtimes = [
        runtime('claude'),
        runtime('codex', status: 'discovering'),
        runtime('grok', status: 'not-logged-in'),
      ]
      ..sessions = [past('last', 1, runtimeId: 'codex')]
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
    await tester.show(find.textContaining('没有建成：没有登录'));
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
    await tester.tapOn(find.text('书房的 Mac'));
    expect(find.text('连接断开了，正在重连…'), findsOneWidget);
    await tester.tap(find.text('公司的 Mac'));
    await tester.pump();
    await tester.tapOn(find.text('客厅的 Mac'));
    expect(computers.all[1].newTask.text.text, '写周报');
    expect(computers.all[0].newTask.text.text, isEmpty);
  });
}
