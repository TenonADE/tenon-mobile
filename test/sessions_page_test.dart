import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_host.dart';

const _config = {'permissionMode': 'auto', 'planMode': false};

Session session(String id, String title, {String projectId = 'p', bool? pinned, String kind = 'main'}) =>
    Session.fromJson({
      'type': 'Session',
      'id': id,
      'projectId': projectId,
      'runtimeId': 'r',
      'title': title,
      'kind': kind,
      'readOnly': false,
      'canDelegate': true,
      'pinned': ?pinned,
      'config': _config,
    });

Turn turn(String id, ExecutionStatus status) =>
    Turn(id: id, runId: 'r', text: '', config: SessionConfig.fromJson(_config), status: status);

void main() {
  testWidgets('显示标题、项目、状态和连接状态，并随事件和列表变化更新', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    late FakeHost host;
    late Computers computers;
    late void Function(Message) push;
    final credited = <String>{};
    var sessions = [
      session('a', '整理下载文件夹'),
      session('b', '写周报', projectId: 'tmp'),
      session('c', '内部步骤', kind: 'subagent'),
    ];
    // 真实的 socket 不受测试时钟控制。
    Future<void> show(Finder finder) async {
      for (var i = 0; i < 200 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(finder, findsOneWidget);
    }

    await tester.runAsync(() async {
      // 测试环境默认拦截所有网络请求。
      HttpOverrides.global = null;
      FlutterSecureStorage.setMockInitialValues({});
      host = await FakeHost.start();
      host.onMessage = (message, send) {
        push = send;
        if (message is Hello) return send(const Welcome(versions: protocolVersions, version: 4));
        if (message is Credit) credited.add(message.streamId);
        if (message is! Request) return;
        final result = switch (message.command) {
          ListProjects() => ListProjectsResult(
            projects: [
              const Project(id: 'p', deviceId: 'host', name: 'tenon', path: '/tenon'),
              const Project(id: 'tmp', deviceId: 'host', name: 'tmp', path: '/tmp', kind: ProjectKind.scratch),
            ],
          ),
          ListSessions() => ListSessionsResult(sessions: sessions),
          GetSnapshot(:final sessionId) => Snapshot(
            sessionId: sessionId,
            cursor: 1,
            entities: [if (sessionId == 'a') turn('t', ExecutionStatus.running)],
            items: const [],
          ),
          Subscribe(:final sessionId) => Subscribed(streamId: sessionId, highWater: 1),
          _ => const Ok(),
        };
        send(Response(requestId: message.requestId, result: result));
      };
      computers = await Computers.load();
      await computers.pair(host.link());
    });
    await tester.pumpWidget(TenonApp(computers));

    await show(find.text('进行中'));
    expect(find.text('已连接 书房的 Mac'), findsOneWidget);
    expect(find.text('整理下载文件夹'), findsOneWidget);
    expect(find.text('tenon'), findsOneWidget);
    expect(find.text('无项目'), findsOneWidget);
    expect(find.text('还没开始'), findsOneWidget);
    expect(find.text('内部步骤'), findsNothing);

    // 电脑收到额度后才推送，之前推的会被客户端当成未知的流丢弃。
    await tester.runAsync(() => until(() => credited.contains('a')));
    push(
      const StreamData(
        streamId: 'a',
        event: TurnEnded(sessionId: 'a', seq: 2, turnId: 't', status: EndStatus.failed),
      ),
    );
    await show(find.text('出错了'));

    sessions = [session('a', '整理下载文件夹', pinned: true), session('d', '新任务')];
    push(const ListChanged(list: ListChangedList.sessions));
    await show(find.text('新任务'));
    expect(find.text('置顶'), findsOneWidget);
    expect(find.text('写周报'), findsNothing);

    await tester.runAsync(() async {
      // 新会话订阅完再断开，否则模拟的电脑会向已关闭的连接回复。
      await until(() => credited.contains('d'));
      await host.close();
      await host.sockets.last.close();
    });
    await show(find.textContaining('正在重连'));
    expect(find.text('连不上'), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox());
    computers.dispose();
  });
}
