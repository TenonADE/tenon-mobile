import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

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
    tester.usePhone();
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    ActivitySummary running(String id, {int waiting = 0}) =>
        activity(id, status: ExecutionStatus.running, waiting: waiting);
    desk
      ..sessions = [
        session('main', title: '主任务'),
        session('child', parent: 'main'),
        session('grandchild', parent: 'child'),
        session('idle', title: '无关的任务'),
      ]
      ..activities = [running('main'), running('child'), running('grandchild', waiting: 1), running('idle')]
      ..items.addAll({
        'main': [_subagent('child', '查资料\n再汇总'), _subagent('gone', '不在列表里', status: ItemStatus.completed)],
        'child': [_subagent('grandchild', '跑脚本')],
        'grandchild': [command('tool', 'ls', status: ItemStatus.pending), _approval(RequestStatus.pending)],
      });
    final computers = await tester.pairWith([desk]);
    await tester.pumpWidget(TenonApp(computers));

    // 收起时在主任务这一行标出来。
    await tester.show(mark('等你处理'));
    expect(mark('进行中'), findsOneWidget);
    await tester.tapOn(find.text('主任务'));
    expect(find.byType(TextField), findsOneWidget);
    await tester.show(find.text('子助手 · 已完成 · 不在列表里'));
    await tester.tapOn(find.text('子助手 · 等你处理 · 查资料'));
    expect(find.text('查资料'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tapOn(find.text('子助手 · 等你处理 · 跑脚本'));
    expect(find.byType(TextField), findsNothing);
    await tester.tapOn(find.text('本次允许'));
    // 会话页给出额度后才推送，之前推的会被丢弃。
    await tester.waitFor(
      () => desk.credited.contains('grandchild') && desk.commands.whereType<DecideApproval>().isNotEmpty,
    );
    final decided = desk.commands.whereType<DecideApproval>().single;
    expect((decided.sessionId, decided.approvalId), ('grandchild', 'approval'));

    desk
      ..send(
        StreamData(
          streamId: 'grandchild',
          event: ItemUpdated(sessionId: 'grandchild', seq: 2, item: _approval(RequestStatus.answered)),
        ),
      )
      ..push(running('grandchild'));
    await tester.show(find.textContaining('已允许'));
    await tester.tapOn(find.byTooltip('返回'));
    await tester.show(find.text('子助手 · 进行中 · 跑脚本'));

    await tester.pumpWidget(const SizedBox());
    computers.dispose();
    await tester.runAsync(desk.host.close);
  });
}
