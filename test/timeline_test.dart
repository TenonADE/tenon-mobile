import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/timeline.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'items.dart';

void main() {
  String text(Timeline timeline, String id) => (timeline.item(id)! as AgentMessageItem).text;

  test('增量接到条目末尾，同一序号只算一次', () {
    final timeline = Timeline(snapshot(5, [agent('a', '你')]));
    timeline.apply(delta(6, 'a', '好'));
    timeline.apply(delta(6, 'a', '好'));
    timeline.apply(delta(5, 'a', '旧'));
    timeline.apply(delta(7, 'a', '。'));
    expect(text(timeline, 'a'), '你好。');
  });

  test('增量只通知所在的条目，不算行的变化', () {
    final timeline = Timeline(snapshot(0, [agent('a', '一'), agent('b', '二')]));
    final rows = timeline.rows;
    final notified = <String>[];
    for (final row in rows) {
      row.entries.single.addListener(() => notified.add(row.id));
    }
    expect(timeline.apply(delta(1, 'b', '三')), isFalse);
    expect(notified, ['b']);
    expect(timeline.rows, same(rows));
  });

  test('还没有文字的回复不占行，收到第一段文字后出现', () {
    final timeline = Timeline(snapshot(0, const []));
    timeline.apply(added(1, agent('a', '')));
    expect(timeline.rows, isEmpty);
    expect(timeline.apply(delta(2, 'a', '好')), isTrue);
    expect(timeline.rows.single.id, 'a');
  });

  test('增量的目标或字段不对时跳过，后面的照常处理', () {
    final timeline = Timeline(snapshot(0, [agent('a', '一')]));
    timeline.apply(delta(1, '陌生条目', '二'));
    timeline.apply(delta(2, 'a', '三', field: ItemDeltaField.output));
    timeline.apply(const UnknownEvent(sessionId: 's', seq: 3, originalType: 'FromTheFuture'));
    timeline.apply(delta(4, 'a', '四'));
    expect(text(timeline, 'a'), '一四');
  });

  test('连续的思考和工具调用合成一行，被回复隔开的分成两行', () {
    final timeline = Timeline(
      snapshot(0, [
        user('u', '看看'),
        const ReasoningItem(id: 'r1', turnId: 't', status: ItemStatus.completed, text: '想'),
        command('c1', 'ls'),
        command('c2', 'pwd'),
        agent('a', '好'),
        command('c3', 'date'),
      ]),
    );
    expect(timeline.rows.map((row) => row.entries.length), [1, 3, 1, 1]);
  });

  test('轮次开始和结束，以及快照里的轮次状态', () {
    final timeline = Timeline(snapshot(1, const [], running: 't1'));
    expect(timeline.activeTurnId, 't1');
    expect(timeline.apply(ended(2, 't1', status: EndStatus.cancelled)), isTrue);
    expect(timeline.activeTurnId, isNull);
    expect(timeline.lastEnd!.status, EndStatus.cancelled);
    timeline.apply(started(3, 't2'));
    expect(timeline.activeTurnId, 't2');
  });

  test('截取末尾时不切开一个字符', () {
    expect(tail('ab🦊', 1), '');
    expect(tail('ab🦊', 2), '🦊');
    expect(tail('ab', 5), 'ab');
  });
}
