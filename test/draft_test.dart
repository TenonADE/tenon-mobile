import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesk desk;

  setUp(() async {
    useRealNetwork();
    desk = await FakeDesk.start();
    desk.sessions = [session('a', title: '写周报'), session('b', title: '订机票')];
  });

  /// 磁盘上第一台电脑的草稿。切到后台时立即写入，不等停顿。
  Future<Object?> saved(Computers computers) async {
    computers
      ..pause()
      ..resume();
    await settle();
    final all = jsonDecode(await const FlutterSecureStorage().read(key: 'drafts') ?? '{}') as Map<String, Object?>;
    return all.values.firstOrNull ?? const <String, Object?>{};
  }

  test('断网后保留打开过的内容，离开再回来草稿还在，恢复后更新，不自动发出', () async {
    desk.items['a'] = [agent('m', '第一版写好了', status: ItemStatus.completed)];
    final computers = await pairAll([desk]);
    final chat = await openSession(computers, desk, 'a');
    final restore = desk.cut();
    await until(() => computers.all.single.buffering && !chat.live);
    expect(chat.displayTimeline!.item('m'), isNotNull);
    chat.draft.text = '再短一点';

    chat.close(page: true);
    chat.open(offline: true);
    expect(chat.timeline!.item('m'), isNotNull);
    expect(chat.draft.text, '再短一点');

    desk
      ..sessions = [session('a', title: '写月报'), session('b')]
      ..items['a'] = [agent('n', '第二版写好了', status: ItemStatus.completed)];
    restore();
    await until(() => chat.live && chat.timeline!.item('n') != null);
    expect(chat.timeline!.item('m'), isNull);
    expect(chat.draft.text, '再短一点');
    expect(chat.canSend, isTrue);
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    expect(await saved(computers), {'a': '再短一点'});
  });

  test('重启后草稿还在，发出后删除', () async {
    desk.answer = (request) => request.command is SendTurn
        ? Response(requestId: request.requestId, result: turn('t', ExecutionStatus.running))
        : null;
    final first = await pairAll([desk]);
    first.all.single.newTask.text.text = '新任务的话';
    first.all.single.conversation('a').draft.text = '再短一点';
    expect(await saved(first), {'new': '新任务的话', 'a': '再短一点'});
    first.all.single.client.close();

    final again = await Computers.load();
    addTearDown(again.dispose);
    await until(() => again.all.single.live);
    expect(again.all.single.newTask.text.text, '新任务的话');
    final chat = await openSession(again, desk, 'a');
    expect(chat.draft.text, '再短一点');
    await chat.send();
    expect(chat.draft.text, isEmpty);
    expect(await saved(again), {'new': '新任务的话'});
  });

  test('任务不再列出时删除它的草稿，移除电脑时全部删除', () async {
    final computers = await pairAll([desk]);
    final computer = computers.all.single;
    for (final id in ['a', 'b']) {
      computer.conversation(id).draft.text = '草稿 $id';
    }
    computer.newTask.text.text = '新任务的话';
    expect(await saved(computers), hasLength(3));

    desk.changeSessions([session('b', title: '订机票')]);
    await until(() => computer.sessions!.length == 1);
    expect(await saved(computers), {'b': '草稿 b', 'new': '新任务的话'});
    // 恢复归档后从空的开始。
    expect(computer.conversation('a').draft.text, isEmpty);

    await computers.remove(computer);
    expect(await saved(computers), isEmpty);
  });
}
