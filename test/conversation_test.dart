import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_link.dart';
import 'items.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<FakeLink> links;
  late DaemonClient client;
  late Conversation conversation;

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));

  FakeLink link() => links.last;

  Future<void> receive(SessionEvent event) async {
    link().receive(StreamData(streamId: 'a', event: event));
    await settle();
  }

  Future<void> fail<C extends Command>(String code) async {
    link().receive(
      Error(
        requestId: link().request<C>().requestId,
        error: CommandError(code: code, message: ''),
      ),
    );
    await settle();
  }

  Iterable<Request> sent<C extends Command>() =>
      links.expand((link) => link.sent).whereType<Request>().where((item) => item.command is C);

  /// 断线并重新连上。
  Future<void> reconnect() async {
    link().drop();
    await settle();
    link().receive(welcome);
    await settle();
  }

  Future<void> open({String? running}) async {
    client.start();
    await settle();
    link().receive(welcome);
    await settle();
    conversation.open();
    await settle();
    link().reply<GetSnapshot>(snapshot(1, [agent('a', '旧')], running: running));
    await settle();
    link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 1));
    await settle();
  }

  setUp(() {
    links = [];
    client = DaemonClient(
      dial: (_) async {
        links.add(FakeLink());
        return links.last;
      },
      // 与 Computer 一致。
      onStatus: (status, _) {
        if (status == ConnectionStatus.open) conversation.confirm();
      },
      onListChanged: (_) {},
      retryDelays: const [Duration.zero],
    );
    conversation = Conversation(client, 's');
  });
  tearDown(() => client.close());

  test('空闲时开始新一轮，确认后才清空输入', () async {
    await open();
    conversation.draft.text = ' 你好 ';
    conversation.send();
    conversation.send();
    await settle();
    expect(sent<SendTurn>(), hasLength(1));
    expect((link().request<SendTurn>().command as SendTurn).text, '你好');
    expect(conversation.sending, isTrue);
    expect(conversation.draft.text, isNotEmpty);
    link().reply<SendTurn>(turn('t', ExecutionStatus.running));
    await settle();
    expect(conversation.sending, isFalse);
    expect(conversation.draft.text, isEmpty);
  });

  test('进行中插话到当前这一轮', () async {
    await open(running: 't1');
    conversation.draft.text = '再快点';
    conversation.send();
    await settle();
    expect((link().request<SteerTurn>().command as SteerTurn).turnId, 't1');
    expect(sent<SendTurn>(), isEmpty);
  });

  test('插话时这一轮刚好结束，改为开始新一轮', () async {
    await open(running: 't1');
    conversation.draft.text = '再快点';
    conversation.send();
    await settle();
    await fail<SteerTurn>('TurnNotActive');
    expect((link().request<SendTurn>().command as SendTurn).text, '再快点');
    expect(link().request<SendTurn>().requestId, isNot(link().request<SteerTurn>().requestId));
  });

  test('被拒绝时保留输入并说明原因，不自动重发', () async {
    await open();
    conversation.draft.text = '你好';
    conversation.send();
    await settle();
    await fail<SendTurn>('TurnBusy');
    expect(conversation.draft.text, '你好');
    expect(conversation.sending, isFalse);
    expect(conversation.failure!.unconfirmed, isFalse);
    expect(sent<SendTurn>(), hasLength(1));
  });

  for (final running in [null, 't1']) {
    test('内容超过一帧时${running == null ? '发送' : '插话'}失败，保留输入，改短后可以再发', () async {
      await open(running: running);
      // 按 UTF-8 字节算超出，按字数算没有。
      final text = '长' * (400 * 1024);
      conversation.draft.text = text;
      await conversation.send();
      expect(conversation.draft.text, text);
      expect(conversation.sending, isFalse);
      expect(conversation.interrupted, isFalse);
      expect((conversation.failure!.error! as CommandError).code, 'FrameTooLarge');
      await reconnect();
      expect([...sent<SendTurn>(), ...sent<SteerTurn>()], isEmpty);
      conversation.draft.text = '短';
      conversation.send();
      await settle();
      expect([...sent<SendTurn>(), ...sent<SteerTurn>()], hasLength(1));
    });
  }

  test('电脑不确定插话有没有送达时保留输入，交给用户决定', () async {
    await open(running: 't1');
    conversation.draft.text = '再快点';
    conversation.send();
    await settle();
    await fail<SteerTurn>('SteerUnconfirmed');
    expect(conversation.draft.text, '再快点');
    expect(conversation.failure!.unconfirmed, isTrue);
    await reconnect();
    expect(sent<SteerTurn>(), hasLength(1));
  });

  test('发送途中断线时保留输入，重连后用同一个请求 ID 核对', () async {
    await open();
    conversation.draft.text = '你好';
    conversation.send();
    await settle();
    await reconnect();
    final [first, second] = sent<SendTurn>().toList();
    expect(second.requestId, first.requestId);
    expect(conversation.draft.text, '你好');
    link().reply<SendTurn>(turn('t', ExecutionStatus.running));
    await settle();
    expect(conversation.draft.text, isEmpty);
    await reconnect();
    expect(sent<SendTurn>(), hasLength(2));
  });

  test('断线期间保留消息流和输入，断线时不能发送也不丢内容', () async {
    await open();
    conversation.draft.text = '你好';
    client.close();
    await conversation.send();
    expect(conversation.draft.text, '你好');
    expect(conversation.interrupted, isTrue);
    expect(conversation.timeline!.rows, hasLength(1));
  });

  test('重取快照时整体替换', () async {
    await open(running: 't1');
    await receive(delta(2, 'a', '新'));
    await receive(const SnapshotRequired(sessionId: 's', seq: 9));
    link().reply<GetSnapshot>(snapshot(9, [agent('b', '只剩这条')]));
    await settle();
    expect(conversation.timeline!.rows.single.id, 'b');
    expect(conversation.running, isFalse);
  });

  test('停止当前这一轮，结束前不重复发', () async {
    await open(running: 't1');
    conversation.stop();
    conversation.stop();
    await settle();
    expect((sent<CancelTurn>().single.command as CancelTurn).turnId, 't1');
    expect(conversation.stopping, isTrue);
    link().reply<CancelTurn>(const Ok());
    await receive(ended(2, 't1', status: EndStatus.cancelled));
    expect(conversation.running, isFalse);
    expect(conversation.stopping, isFalse);
  });
}
