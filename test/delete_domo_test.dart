import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/delete_domo_dialog.dart';

import 'fake_desk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('删除范围含已归档的话题和任务，不含独立对话，已归档的不算进行中', () async {
    useRealNetwork();
    final desk = await FakeDesk.start();
    Map<String, Object?> from(String id) => {
      'delegatedFrom': {'sessionId': id, 'delegationId': 'd-$id'},
    };
    const topic = {'topicOf': 'lead'};
    const archived = {'archived': true};
    const background = {'background': true};
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('lead'),
        session('topic', more: topic),
        session('task', more: {...from('topic'), ...background}),
        session('helper', parent: 'task'),
        session('loose', more: background),
      ];
    final computers = await pairAll([desk]);
    final impact = domoDeleteImpact(
      computers,
      computers.all.single,
      'lead',
      extraSessions: [
        session('topic', more: {...topic, ...archived}),
        session('old-topic', more: {...topic, ...archived}),
        session('old-task', more: {...from('old-topic'), ...background}),
      ],
    );
    expect(impact, (topics: 2, localTasks: 2, remoteTasks: 0, runningCount: 1));
  });
}
