import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/uploads.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

const parts = [
  ContextSection(kind: .recentMessages, count: 2, omitted: 1, estimatedTokens: 8, text: '交接原文'),
  ContextSection(kind: .tools, count: 0, omitted: 0, estimatedTokens: 0, text: '', error: 'unavailable'),
];

RemoteRuntime other(String name, {PeerAccess access = PeerAccess.full, bool enabled = true}) => RemoteRuntime(
  peerId: name,
  name: name,
  runtime: runtime('r', harness: 'codex'),
  remoteExecution: true,
  remoteExecutionEnabled: enabled,
  access: access,
);

Future<FakeDesk> start(WidgetTester t) async {
  t.usePhone();
  final desk = (await t.runAsync(() {
    useRealNetwork();
    return FakeDesk.start(name: '项目机');
  }))!;
  return desk
    ..runtimes = [runtime('r'), runtime('codex')]
    ..sessions = [session('s', title: '原对话')]
    ..items['s'] = [user('u', '第一条')];
}

Future<Conversation> open(WidgetTester t, FakeDesk desk) async {
  final computer = (await t.openChat([desk], find.byType(TextField))).all.single;
  final chat = computer.conversation('s');
  await t.waitFor(() => chat.live && computer.runtimes.isNotEmpty);
  return chat;
}

Future<void> pick(WidgetTester t, [String name = 'Codex']) async {
  await t.tapOn(find.text('SMALL'));
  await t.tapOn(find.text('换 Agent'));
  await t.tapOn(find.text(name));
  await t.tapAt(const Offset(10, 50));
  await t.pumpAndSettle();
}

void main() {
  final target = session('next', title: '新对话', more: {'runtimeId': 'codex'});
  testWidgets('在模型页选 Agent，预览不提交，首句和附件只送到新对话', (t) async {
    final desk = await start(t);
    final chat = await open(t, desk);
    desk.answer = (req) => switch (req.command) {
      PreviewHandoff() => Response(
        requestId: req.requestId,
        result: const HandoffPreview(fromSessionId: 's', sections: parts, estimatedTokens: 8),
      ),
      Handoff() => Response(requestId: req.requestId, result: target),
      _ => null,
    };
    chat.draft.text = '继续';
    chat.uploads.files.add(UploadFile.uploaded('file', 'a.txt'));
    await pick(t);
    await t.show(find.textContaining('发送后会在新对话里继续'));
    await t.tapOn(find.text('预览'));
    await t.show(find.text('交接原文'));
    await t.tapAt(const Offset(10, 50));
    await t.pumpAndSettle();
    expect(desk.commands.whereType<Handoff>(), isEmpty);
    await t.tapOn(find.byTooltip('发送'));
    await t.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    await t.pumpAndSettle();
    expect(t.widget<SessionPage>(find.byType(SessionPage)).session.id, 'next');
    final turn = desk.commands.whereType<SendTurn>().single;
    expect(turn.sessionId, 'next');
    expect(turn.text, '继续');
    expect(turn.attachments, ['file']);
    expect(desk.commands.whereType<Handoff>().single.toRuntimeId, 'codex');
    expect(chat.draft.text, isEmpty);
    expect(chat.uploads.files, isEmpty);
  });

  testWidgets('提示权限变化，取消恢复之前的权限，离开只丢弃未发送的选择', (t) async {
    final desk = await start(t);
    final chat = await open(t, desk);
    final host = chat.computer!;
    host.choices.remember(host.host.id, 'codex', const SessionConfig(permissionMode: .fullAccess));
    chat.configure(chat.session!, const SessionConfig(permissionMode: .approvalRequired));
    chat.draft.text = '还没发';
    chat.uploads.files.add(UploadFile.uploaded('a', 'a.txt'));
    chat.pickAgent(desk.runtimes.last);
    await t.show(find.textContaining('权限将改为“完全访问”'));
    await t.tapOn(find.text('取消'));
    expect(chat.configOf(chat.session!).permissionMode, PermissionMode.approvalRequired);
    chat.pickAgent(desk.runtimes.last);
    await t.tapOn(find.byTooltip("返回"));
    await t.pumpAndSettle();
    expect(chat.handoff.runtime, isNull);
    expect(chat.configOf(chat.session!).permissionMode, PermissionMode.auto);
    expect(chat.draft.text, '还没发');
    expect(chat.uploads.files.single.id, 'a');
    expect(desk.commands.whereType<Handoff>(), isEmpty);
  });

  testWidgets('交接被拒绝后原文、原 Agent 和选择不变', (t) async {
    final desk = await start(t);
    final chat = await open(t, desk);
    desk.answer = (req) => req.command is Handoff
        ? Error(
            requestId: req.requestId,
            error: const CommandError(code: 'SessionBusy', message: 'busy'),
          )
        : null;
    chat.pickAgent(desk.runtimes.last);
    chat.draft.text = '继续';
    chat.send();
    await t.waitFor(() => chat.failure != null);
    expect(chat.session!.runtimeId, 'r');
    expect(chat.handoff.runtime!.id, 'codex');
    expect(chat.draft.text, '继续');
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
  });

  testWidgets('交接成功但回复丢失，用相同 ID 核对，连点也只发一次', (t) async {
    final desk = await start(t);
    final chat = await open(t, desk);
    final ids = <String>[];
    desk.answer = (req) {
      if (req.command is! Handoff) return null;
      ids.add(req.requestId);
      if (ids.length > 1) return Response(requestId: req.requestId, result: target);
      desk.sessions.add(target);
      Future.microtask(desk.host.sockets.last.close);
      return const Pong();
    };
    chat.pickAgent(desk.runtimes.last);
    chat.draft.text = '继续';
    chat.send();
    chat.send();
    await t.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    expect(ids, hasLength(2));
    expect(ids.toSet(), hasLength(1));
    expect(desk.commands.whereType<SendTurn>().single.sessionId, 'next');
    expect(chat.handoff.runtime, isNull);
  });

  testWidgets('退出后迟到的交接仍发到新对话，不拉回页面，首句失败重试不再交接', (t) async {
    final desk = await start(t);
    final chat = await open(t, desk);
    Request? pending;
    desk.answer = (req) {
      if (req.command is Handoff) {
        pending = req;
        return const Pong();
      }
      return req.command is SendTurn
          ? Error(
              requestId: req.requestId,
              error: const CommandError(code: 'InternalError', message: 'failed'),
            )
          : null;
    };
    chat.pickAgent(desk.runtimes.last);
    chat.draft.text = '继续';
    await t.tapOn(find.byTooltip('发送'));
    await t.waitFor(() => pending != null);
    await t.tapOn(find.byTooltip("返回"));
    await t.pumpAndSettle();
    desk.send(Response(requestId: pending!.requestId, result: target));
    final next = chat.computer!.conversation('next');
    await t.waitFor(() => next.failure != null);
    expect(find.byType(SessionPage), findsNothing);
    expect(next.draft.text, '继续');
    desk.answer = null;
    next.open();
    await t.waitFor(() => next.live);
    next.send();
    await t.waitFor(() => desk.commands.whereType<SendTurn>().length == 2);
    expect(desk.commands.whereType<SendTurn>().map((c) => c.sessionId), ['next', 'next']);
    expect(desk.commands.whereType<Handoff>(), hasLength(1));
    next.close();
  });

  testWidgets('空话题切换后留在同一对话，第一句在切换后发', (t) async {
    final desk = await start(t);
    desk.sessions = [
      session('s', more: {'topicOf': 'main'}),
    ];
    desk.items.clear();
    final chat = await open(t, desk);
    desk.answer = (req) => req.command is Handoff
        ? Response(
            requestId: req.requestId,
            result: session('s', more: {'topicOf': 'main', 'runtimeId': 'codex'}),
          )
        : null;
    await pick(t);
    expect(find.text('预览'), findsNothing);
    chat.draft.text = '讨论';
    chat.send();
    await t.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    expect(chat.session!.runtimeId, 'codex');
    expect(desk.commands.whereType<SendTurn>().single.sessionId, 's');
  });

  testWidgets('交接、整理卡片默认折叠，展开分段，点来源和去向往返', (t) async {
    final desk = await start(t);
    desk.sessions.add(target);
    desk.items['s'] = [const HandoffToItem(id: 'out', status: 'completed', toSessionId: 'next')];
    desk.items['next'] = const [
      HandoffItem(id: 'in', status: 'completed', fromSessionId: 's', sections: parts, estimatedTokens: 8),
      ContextRefreshItem(id: 'tidy', status: .completed, trigger: .manual, sections: parts, estimatedTokens: 8),
      ContextRefreshItem(
        id: 'failed',
        status: .failed,
        trigger: .manual,
        sections: [],
        estimatedTokens: 0,
        reason: '整理超时',
      ),
    ];
    await open(t, desk);
    await t.tapOn(find.text('已交给“新对话”接着做'));
    await t.show(find.text('接着“原对话”继续'));
    expect(find.text('交接原文'), findsNothing);
    expect(find.text('整理超时'), findsOneWidget);
    final expand = find.byTooltip('查看带过来的内容');
    await t.tapOn(expand.first);
    expect(find.text('交接原文'), findsOneWidget);
    expect(find.textContaining('另有 1 条没带上'), findsOneWidget);
    expect(find.textContaining('没有取到内容'), findsOneWidget);
    await t.tapOn(expand);
    expect(find.text('交接原文'), findsNWidgets(2));
    await t.tapOn(find.text('接着“原对话”继续'));
    expect(t.widget<SessionPage>(find.byType(SessionPage)).session.id, 's');
  });

  testWidgets('换 Agent 和新对话按电脑区分同名 Agent，带上 remote，权限不足说明原因', (t) async {
    final desk = await start(t);
    desk.settings = const PeerFeatures(remoteRun: true);
    final remotes = [other('工作站'), other('只读机', access: .readOnly), other('未开启', enabled: false)];
    desk.answer = (req) => switch (req.command) {
      ListRemoteRuntimes() => Response(
        requestId: req.requestId,
        result: RemoteRuntimes(runtimes: remotes),
      ),
      Handoff() || CreateSession() => Response(
        requestId: req.requestId,
        result: session(
          req.command is Handoff ? 'next' : 'new',
          more: {
            'remote': {'peerId': '工作站'},
          },
        ),
      ),
      _ => null,
    };
    final chat = await open(t, desk);
    await t.tapOn(find.text('SMALL'));
    await t.tapOn(find.text('换 Agent'));
    await t.show(find.text('对方只给了只读权限'));
    expect(find.textContaining('项目机 上的“设置 → Agent”'), findsOneWidget);
    await t.tapOn(find.text('工作站 · Codex'));
    expect(chat.handoff.remote?.peerId, '工作站');
    chat.draft.text = '继续';
    chat.send();
    await t.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    expect(desk.commands.whereType<Handoff>().single.remote?.peerId, '工作站');
    final task = chat.computer!.newTask;
    task.load();
    await t.waitFor(() => task.runtimes != null);
    expect(task.remote?.peerId, '工作站');
    task.pickRuntime('r');
    expect(task.remote, isNull);
    task.pickRuntime('r', const RemoteTarget(peerId: '工作站'));
    task.text.text = '新任务';
    task.start();
    await t.waitFor(() => desk.commands.whereType<CreateSession>().isNotEmpty);
    expect(desk.commands.whereType<CreateSession>().single.remote?.peerId, '工作站');
  });

  testWidgets('短断线保留远端交接提示，不能预览或发送', (t) async {
    final desk = await start(t);
    final agent = other('工作站');
    desk.settings = const PeerFeatures(remoteRun: true);
    desk.answer = (req) => req.command is ListRemoteRuntimes
        ? Response(
            requestId: req.requestId,
            result: RemoteRuntimes(runtimes: [agent]),
          )
        : null;
    final chat = await open(t, desk);
    await t.waitFor(() => chat.computer!.remotes.isNotEmpty);
    chat.pickAgent(agent.runtime, const RemoteTarget(peerId: '工作站'));
    chat.draft.text = '继续';
    final hint = find.textContaining('发送后会在新对话里继续');
    await t.show(hint);
    expect(chat.canSend, isTrue);
    final restore = desk.cut();
    await t.waitFor(() => chat.computer!.buffering);
    expect(hint, findsOneWidget);
    expect(find.textContaining('电脑已离线'), findsNothing);
    expect(find.textContaining('暂时不可用'), findsNothing);
    expect(chat.canSend, isFalse);
    expect(find.text('预览'), findsNothing);
    desk.answer = (request) => request.command is ListRemoteRuntimes ? const Pong() : null;
    restore();
    await t.waitFor(() => chat.live);
    expect(hint, findsOneWidget);
    expect(find.textContaining('暂时不可用'), findsNothing);
    expect(chat.canSend, isFalse);
    desk.cut();
    await t.waitOffline();
    expect(find.textContaining('电脑已离线'), findsOneWidget);
  });

  testWidgets('远端目录更新后撤销访问，不能回退到本机同名 Agent', (t) async {
    final desk = await start(t);
    desk.settings = const PeerFeatures(remoteRun: true);
    var agent = other('工作站');
    desk.answer = (req) => req.command is ListRemoteRuntimes
        ? Response(
            requestId: req.requestId,
            result: RemoteRuntimes(runtimes: [agent]),
          )
        : null;
    final chat = await open(t, desk);
    final host = chat.computer!;
    await t.waitFor(() => host.remotes.isNotEmpty);
    chat.pickAgent(agent.runtime, const RemoteTarget(peerId: '工作站'));
    chat.draft.text = '继续';
    expect(chat.canSend, isTrue);
    agent = other('工作站', access: .readOnly);
    desk.send(const ListChanged(list: ListChangedList.remoteRuntimes));
    await t.waitFor(() => !chat.canSend);
    await chat.send();
    expect(desk.commands.whereType<Handoff>(), isEmpty);
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    expect(chat.draft.text, '继续');
  });

  testWidgets('新对话默认用上次的远端 Agent，写了内容后它断开也不换成本机的', (t) async {
    final desk = await start(t);
    desk.settings = const PeerFeatures(remoteRun: true);
    var agent = other('工作站');
    desk.answer = (req) => req.command is ListRemoteRuntimes
        ? Response(
            requestId: req.requestId,
            result: RemoteRuntimes(runtimes: [agent]),
          )
        : null;
    final host = (await open(t, desk)).computer!;
    await t.waitFor(() => host.remotes.isNotEmpty);
    const place = RemoteTarget(peerId: '工作站');
    host.choices.remember(host.host.id, 'r', const SessionConfig(), remote: place);
    final task = host.newTask;
    task.load();
    await t.waitFor(() => task.runtimes != null);
    task.text.text = '在工作站上做';
    expect(task.ready, isTrue);
    agent = other('工作站', enabled: false);
    desk.send(const ListChanged(list: ListChangedList.remoteRuntimes));
    await t.waitFor(() => !task.ready);
    expect(task.remote?.peerId, '工作站');
    task.pickRuntime('r');
    expect([task.ready, task.remote], [true, null]);
  });

  testWidgets('话题换 Agent 沿用主对话的仅计划和权限', (t) async {
    final desk = await start(t);
    final main = session(
      's',
      more: {
        'config': {'permissionMode': 'full-access', 'planMode': true},
      },
    );
    desk
      ..runtimes = [runtime('r'), runtime('codex', planMode: true)]
      ..sessions = [main];
    final topic = (await open(t, desk)).computer!.newTopic(main);
    topic.load();
    await t.waitFor(() => topic.runtimes != null);
    topic.pickRuntime('codex');
    expect([topic.config.permissionMode, topic.config.planMode], [PermissionMode.fullAccess, true]);
  });

  testWidgets('要交接到新对话时没有自动批准，不会批准原对话的请求', (t) async {
    final desk = await start(t);
    desk.sessions = [
      session('s', title: '原对话', more: {'unattended': true}),
    ];
    final chat = await open(t, desk);
    final icon = find.bySemanticsLabel(RegExp('自动批准'));
    await t.show(icon);
    chat.pickAgent(runtime('codex'));
    await t.pumpAndSettle();
    expect(icon, findsNothing);
    chat.keepAgent();
    await t.show(icon);
  });

  testWidgets('正忙不能把换 Agent 的消息作为插话或排队发出，基础中继标明限制', (t) async {
    final desk = await start(t);
    desk.relayTier = RelayTier.ordinary;
    desk.entities['s'] = [turn('t', ExecutionStatus.running)];
    final chat = await open(t, desk);
    await t.tapOn(find.text('SMALL'));
    await t.tapOn(find.text('换 Agent'));
    expect(find.textContaining('基础中继不能选'), findsOneWidget);
    await t.tapOn(find.text('Codex'));
    await t.tapAt(const Offset(10, 50));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    chat.draft.text = '等一下';
    await t.show(find.textContaining('先停止或等它结束'));
    expect(chat.canSend, isFalse);
    await chat.send(queue: true);
    expect(chat.box.items, isEmpty);
    expect(desk.commands.whereType<Handoff>(), isEmpty);
  });
}
