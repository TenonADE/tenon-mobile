import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/outbox.dart';
import 'package:tenon_mobile/state/uploads.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

RemoteRuntime other(String name, {PeerAccess access = PeerAccess.full, bool enabled = true}) => RemoteRuntime(
  peerId: name,
  name: name,
  runtime: runtime('r', harness: 'codex'),
  remoteExecution: true,
  remoteExecutionEnabled: enabled,
  access: access,
);

const workstation = RemoteTarget(peerId: '工作站');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final target = session('next', title: '新对话', more: {'runtimeId': 'codex'});
  late FakeDesk desk;
  late Computers computers;

  setUp(() async {
    useRealNetwork();
    desk = await FakeDesk.start(name: '项目机');
    desk
      ..runtimes = [runtime('r'), runtime('codex')]
      ..sessions = [session('s', title: '原对话')]
      ..items['s'] = [user('u', '第一条')];
  });

  Future<Conversation> open() async {
    computers = await pairAll([desk]);
    return openSession(computers, desk);
  }

  Iterable<C> sent<C extends Command>() => desk.commands.whereType<C>();

  /// 项目电脑提供的远端 Agent。
  void offer(List<RemoteRuntime> Function() remotes) {
    desk
      ..settings = const PeerFeatures(remoteRun: true)
      ..answer = (req) => switch (req.command) {
        ListRemoteRuntimes() => Response(
          requestId: req.requestId,
          result: RemoteRuntimes(runtimes: remotes()),
        ),
        Handoff() || CreateSession() => Response(
          requestId: req.requestId,
          result: session(req.command is Handoff ? 'next' : 'new', more: {'remote': workstation.toJson()}),
        ),
        _ => null,
      };
  }

  test('换 Agent 在发送时才提交，首句和附件只送到新对话', () async {
    final chat = await open();
    desk.answer = (req) => req.command is Handoff ? Response(requestId: req.requestId, result: target) : null;
    chat.draft.text = '继续';
    chat.uploads.files.add(UploadFile.uploaded('file', 'a.txt'));
    chat.pickAgent(desk.runtimes.last);
    await settle();
    expect(sent<Handoff>(), isEmpty);
    String? opened;
    unawaited(chat.send(open: (session) => opened = session.id));
    await until(() => sent<SendTurn>().isNotEmpty);
    expect(opened, 'next');
    final turn = sent<SendTurn>().single;
    expect((turn.sessionId, turn.text), ('next', '继续'));
    expect(turn.attachments, ['file']);
    expect(sent<Handoff>().single.toRuntimeId, 'codex');
    expect(chat.draft.text, isEmpty);
    expect(chat.uploads.files, isEmpty);
  });

  test('取消恢复之前改的权限，离开只丢弃未发送的选择，草稿和附件还在', () async {
    final chat = await open();
    final host = computers.all.single;
    host.choices.remember(host.host.id, 'codex', const SessionConfig(permissionMode: .fullAccess));
    chat.configure(chat.session!, const SessionConfig(permissionMode: .approvalRequired));
    chat.draft.text = '还没发';
    chat.uploads.files.add(UploadFile.uploaded('a', 'a.txt'));
    chat.pickAgent(desk.runtimes.last);
    expect(chat.configOf(chat.session!).permissionMode, PermissionMode.fullAccess);
    chat.keepAgent();
    expect(chat.handoff.runtime, isNull);
    expect(chat.configOf(chat.session!).permissionMode, PermissionMode.approvalRequired);
    chat.pickAgent(desk.runtimes.last);
    chat.close(page: true);
    expect(chat.handoff.runtime, isNull);
    expect(chat.configOf(chat.session!).permissionMode, PermissionMode.auto);
    expect(chat.draft.text, '还没发');
    expect(chat.uploads.files.single.id, 'a');
    expect(sent<Handoff>(), isEmpty);
  });

  test('交接被拒绝后原文、原 Agent 和选择不变', () async {
    final chat = await open();
    desk.answer = (req) => req.command is Handoff
        ? Error(
            requestId: req.requestId,
            error: const CommandError(code: 'SessionBusy', message: 'busy'),
          )
        : null;
    chat.pickAgent(desk.runtimes.last);
    chat.draft.text = '继续';
    await chat.send();
    expect(chat.failure, isNotNull);
    expect(chat.session!.runtimeId, 'r');
    expect(chat.handoff.runtime!.id, 'codex');
    expect(chat.draft.text, '继续');
    expect(sent<SendTurn>(), isEmpty);
  });

  test('交接成功但回复丢失，用相同 ID 核对，连点也只发一次', () async {
    final chat = await open();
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
    unawaited(chat.send());
    unawaited(chat.send());
    await until(() => sent<SendTurn>().isNotEmpty);
    expect(ids, hasLength(2));
    expect(ids.toSet(), hasLength(1));
    expect(sent<SendTurn>().single.sessionId, 'next');
    expect(chat.handoff.runtime, isNull);
  });

  test('退出后迟到的交接仍发到新对话，不拉回页面，首句失败重试不再交接', () async {
    final chat = await open();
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
    var opened = false;
    unawaited(chat.send(open: (_) => opened = true));
    await until(() => pending != null);
    chat.close(page: true);
    desk.send(Response(requestId: pending!.requestId, result: target));
    final next = computers.all.single.conversation('next');
    await until(() => next.failure != null);
    expect(opened, isFalse);
    expect(next.draft.text, '继续');
    desk.answer = null;
    next.open();
    await until(() => next.live);
    await next.send();
    expect(sent<SendTurn>().map((c) => c.sessionId), ['next', 'next']);
    expect(sent<Handoff>(), hasLength(1));
  });

  test('空话题切换后留在同一对话，第一句在切换后发', () async {
    desk
      ..sessions = [
        session('s', more: {'topicOf': 'main'}),
      ]
      ..items.clear();
    final chat = await open();
    desk.answer = (req) => req.command is Handoff
        ? Response(
            requestId: req.requestId,
            result: session('s', more: {'topicOf': 'main', 'runtimeId': 'codex'}),
          )
        : null;
    chat.pickAgent(desk.runtimes.last);
    chat.draft.text = '讨论';
    await chat.send();
    expect(chat.session!.runtimeId, 'codex');
    expect(sent<SendTurn>().single.sessionId, 's');
  });

  test('换 Agent 期间不能把排队的消息退回输入框', () async {
    desk
      ..coordinator = 'lead'
      ..sessions = [domo('s')];
    final chat = await open();
    final item = Queued(id: 'q', text: '排队的', files: const [], partners: const []);
    chat.box
      ..paused = true
      ..items.add(item);
    chat.pickAgent(desk.runtimes.last);
    Request? held;
    desk.answer = (req) {
      if (req.command is! Handoff) return null;
      held = req;
      return const Pong();
    };
    chat.draft.text = '核对版本';
    unawaited(chat.send());
    await until(() => held != null);
    chat.remove(item, edit: true);
    expect(chat.draft.text, '核对版本');
    expect(chat.box.items, hasLength(2));
    expect(chat.box.items.first.sent, isA<Handoff>());
    expect(chat.box.items.last, same(item));
    desk
      ..answer = null
      ..send(
        Response(requestId: held!.requestId, result: Session.fromJson({...domo('s').toJson(), 'runtimeId': 'codex'})),
      );
    await until(() => sent<SendTurn>().isNotEmpty);
    expect(sent<SendTurn>().single.text, '核对版本');
  });

  test('按电脑区分同名 Agent，交接和新对话都带上 remote', () async {
    final remotes = [other('工作站'), other('只读机', access: .readOnly), other('未开启', enabled: false)];
    offer(() => remotes);
    final chat = await open();
    final host = computers.all.single;
    await until(() => host.remotes.isNotEmpty);
    expect(remotes.map(host.canRun), [true, false, false]);
    chat.pickAgent(remotes.first.runtime, workstation);
    expect(chat.handoff.remote?.peerId, '工作站');
    chat.draft.text = '继续';
    unawaited(chat.send());
    await until(() => sent<SendTurn>().isNotEmpty);
    expect(sent<Handoff>().single.remote?.peerId, '工作站');
    final task = host.newTask;
    await task.load();
    expect(task.remote?.peerId, '工作站');
    task.pickRuntime('r');
    expect(task.remote, isNull);
    task.pickRuntime('r', workstation);
    task.text.text = '新任务';
    await task.start();
    expect(sent<CreateSession>().single.remote?.peerId, '工作站');
  });

  test('短断线和重连后还没读到远端目录时不能发送', () async {
    final agent = other('工作站');
    offer(() => [agent]);
    final chat = await open();
    final host = computers.all.single;
    await until(() => host.remotes.isNotEmpty);
    chat.pickAgent(agent.runtime, workstation);
    chat.draft.text = '继续';
    expect(chat.canSend, isTrue);
    final restore = desk.cut();
    await until(() => host.buffering);
    expect(chat.canSend, isFalse);
    desk.answer = (request) => request.command is ListRemoteRuntimes ? const Pong() : null;
    restore();
    await until(() => chat.live);
    expect(chat.canSend, isFalse);
    expect(chat.handoff.remote?.peerId, '工作站');
  });

  test('远端目录更新后撤销访问，不能回退到本机同名 Agent', () async {
    var agent = other('工作站');
    offer(() => [agent]);
    final chat = await open();
    await until(() => computers.all.single.remotes.isNotEmpty);
    chat.pickAgent(agent.runtime, workstation);
    chat.draft.text = '继续';
    expect(chat.canSend, isTrue);
    agent = other('工作站', access: .readOnly);
    desk.send(const ListChanged(list: ListChangedList.remoteRuntimes));
    await until(() => !chat.canSend);
    await chat.send();
    expect(sent<Handoff>(), isEmpty);
    expect(sent<SendTurn>(), isEmpty);
    expect(chat.draft.text, '继续');
  });

  test('新对话默认用上次的远端 Agent，写了内容后它断开也不换成本机的', () async {
    var agent = other('工作站');
    offer(() => [agent]);
    await open();
    final host = computers.all.single;
    await until(() => host.remotes.isNotEmpty);
    host.choices.remember(host.host.id, 'r', const SessionConfig(), remote: workstation);
    final task = host.newTask;
    await task.load();
    task.text.text = '在工作站上做';
    expect(task.ready, isTrue);
    agent = other('工作站', enabled: false);
    desk.send(const ListChanged(list: ListChangedList.remoteRuntimes));
    await until(() => !task.ready);
    expect(task.remote?.peerId, '工作站');
    task.pickRuntime('r');
    expect([task.ready, task.remote], [true, null]);
  });

  test('正忙时换 Agent 的消息不能作为插话或排队发出', () async {
    desk.entities['s'] = [turn('t', ExecutionStatus.running)];
    final chat = await open();
    chat.pickAgent(desk.runtimes.last);
    chat.draft.text = '等一下';
    expect(chat.canSend, isFalse);
    await chat.send(queue: true);
    expect(chat.box.items, isEmpty);
    expect(sent<Handoff>(), isEmpty);
    expect(sent<SteerTurn>(), isEmpty);
    expect(chat.draft.text, '等一下');
  });
}
