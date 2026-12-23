import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_host.dart';
import 'fake_link.dart';
import 'items.dart';

Session _session(String id, {String? title, String? parent}) => Session.fromJson({
  'type': 'Session',
  'id': id,
  'projectId': 'p',
  'runtimeId': 'r',
  'title': ?title,
  'kind': parent == null ? 'main' : 'subagent',
  'readOnly': parent != null,
  'canDelegate': parent == null,
  'parentSessionId': ?parent,
  'config': {'permissionMode': 'auto', 'planMode': false},
});

SubagentItem _subagent(String childSessionId, String task, {ItemStatus status = ItemStatus.running}) =>
    SubagentItem(id: 'to-$childSessionId', turnId: 't', status: status, childSessionId: childSessionId, task: task);

ApprovalItem _approval(RequestStatus status) => ApprovalItem(
  id: 'approval',
  turnId: 't',
  parentItemId: 'tool',
  status: status,
  prompt: '要运行吗？',
  options: const [ApprovalDecision.allowOnce, ApprovalDecision.deny],
  decision: status == RequestStatus.pending ? null : ApprovalDecision.allowOnce,
  decidedBy: status == RequestStatus.pending ? null : ApprovalItemDecidedBy.user,
);

void main() {
  testWidgets('嵌套的子助手等审批时，任务和每一层都标出来，点进去能处理', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    addTearDown(tester.view.reset);
    late FakeHost host;
    late Computers computers;
    late void Function(Message) push;
    final credited = <String>{};
    DecideApproval? decided;
    final items = {
      'main': [_subagent('child', '查资料\n再汇总'), _subagent('gone', '不在列表里', status: ItemStatus.completed)],
      'child': [_subagent('grandchild', '跑脚本')],
      'grandchild': [command('tool', 'ls', status: ItemStatus.pending), _approval(RequestStatus.pending)],
      'idle': <SessionItem>[],
    };

    // 真实的 socket 不受测试时钟控制，收到后又要推进测试时钟才会处理。
    Future<void> wait(bool Function() ready) async {
      for (var i = 0; i < 200 && !ready(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(ready(), isTrue);
    }

    Future<void> show(Finder finder) async {
      await wait(() => finder.evaluate().isNotEmpty);
      expect(finder, findsOneWidget);
    }

    /// 点开后等页面切换的动画放完。
    Future<void> open(String text) async {
      await show(find.text(text));
      await tester.tap(find.text(text));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.runAsync(() async {
      HttpOverrides.global = null;
      FlutterSecureStorage.setMockInitialValues({});
      host = await FakeHost.start();
      host.onMessage = (message, send) {
        push = send;
        if (message is Hello) return send(welcome);
        if (message is Credit) credited.add(message.streamId);
        if (message is! Request) return;
        if (message.command case final DecideApproval command) decided = command;
        send(
          Response(
            requestId: message.requestId,
            result: switch (message.command) {
              ListProjects() => const ListProjectsResult(projects: []),
              ListSessions() => ListSessionsResult(
                sessions: [
                  _session('main', title: '主任务'),
                  _session('child', parent: 'main'),
                  _session('grandchild', parent: 'child'),
                  _session('idle', title: '无关的任务'),
                ],
              ),
              GetSnapshot(:final sessionId) => Snapshot(
                sessionId: sessionId,
                cursor: 1,
                entities: [turn('t', ExecutionStatus.running)],
                items: items[sessionId]!,
              ),
              // 同一会话有列表和会话页两个订阅。
              Subscribe(:final sessionId) => Subscribed(streamId: '$sessionId:${message.requestId}', highWater: 1),
              _ => const Ok(),
            },
          ),
        );
      };
      computers = await Computers.load();
      await computers.pair(host.link());
    });
    await tester.pumpWidget(TenonApp(computers));

    await show(find.text('等你处理'));
    expect(find.text('进行中'), findsOneWidget);
    await open('主任务');
    expect(find.byType(TextField), findsOneWidget);
    await show(find.text('子助手 · 已完成 · 不在列表里'));
    await open('子助手 · 等你处理 · 查资料');
    expect(find.text('查资料'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await open('子助手 · 等你处理 · 跑脚本');
    expect(find.byType(TextField), findsNothing);
    await open('本次允许');
    // 列表和会话页的订阅都给出额度后才推送，之前推的会被丢弃。
    Iterable<String> streams() => credited.where((id) => id.startsWith('grandchild:'));
    await wait(() => decided != null && streams().length == 2);
    expect((decided!.sessionId, decided!.approvalId), ('grandchild', 'approval'));

    for (final streamId in streams()) {
      push(
        StreamData(
          streamId: streamId,
          event: ItemUpdated(sessionId: 'grandchild', seq: 2, item: _approval(RequestStatus.answered)),
        ),
      );
    }
    await show(find.textContaining('已允许'));
    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await show(find.text('子助手 · 进行中 · 跑脚本'));

    await tester.pumpWidget(const SizedBox());
    computers.dispose();
    await tester.runAsync(host.close);
  });
}
