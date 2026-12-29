import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/batch_draft.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/reply.dart';
import 'package:tenon_mobile/ui/question_card.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_link.dart';
import 'items.dart';

SessionItem _question(String id, {bool secret = false, String status = 'pending'}) => SessionItem.fromJson({
  'type': 'question',
  'id': id,
  'turnId': 't',
  'parentItemId': 'tool',
  'status': status,
  'prompt': '选哪个？',
  'options': <Object?>[],
  'multiSelect': false,
  'allowFreeText': true,
  'secret': secret,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<FakeLink> links;
  late DaemonClient client;
  late Conversation chat;

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));
  FakeLink link() => links.last;
  List<Request> sent<C extends Command>() => [
    for (final link in links)
      for (final message in link.sent)
        if (message is Request && message.command is C) message,
  ];

  Future<void> open(List<SessionItem> items, {String? running}) async {
    client.start();
    await settle();
    link().receive(welcome);
    chat.open();
    await settle();
    link().reply<GetSnapshot>(snapshot(1, items, running: running));
    await settle();
    link().reply<Subscribe>(const Subscribed(streamId: 'a', highWater: 1));
    await settle();
  }

  Future<void> receive(SessionEvent event) async {
    link().receive(StreamData(streamId: 'a', event: event));
    await settle();
  }

  Future<void> fail<C extends Command>(String code) async {
    link().receive(
      Error(
        requestId: link().request<C>().requestId,
        error: CommandError(code: code, message: '原因'),
      ),
    );
    await settle();
  }

  Future<void> reconnect() async {
    link().drop();
    await settle();
    link().receive(welcome);
    await settle();
  }

  Future<bool> decide(String id, [ApprovalDecision decision = ApprovalDecision.allowOnce]) =>
      chat.respond(id, DecideApproval(sessionId: 's', approvalId: id, decision: decision));

  Future<bool> answer(String text) => chat.respond(
    'q',
    AnswerQuestion(
      sessionId: 's',
      questionId: 'q',
      answer: QuestionAnswer(selected: const [], text: text),
    ),
  );

  setUp(() {
    links = [];
    client = DaemonClient(
      dial: directOnly(() async {
        links.add(FakeLink());
        return links.last;
      }),
      // 与 Computer 一致。
      onStatus: (status, _) {
        if (status == ConnectionStatus.open) chat.confirm();
      },
      onRoutes: (_) {},
      onListChanged: (_) {},
      onActivities: (_) {},
      retryDelays: const [Duration.zero],
    );
    chat = Conversation(client, 's');
  });
  tearDown(() => client.close());

  group('审批', () {
    test('连点只提交第一次，电脑接受后到条目更新前不能再点', () async {
      await open([approval('a')]);
      final first = decide('a');
      expect(await decide('a', ApprovalDecision.deny), isFalse);
      expect((sent<DecideApproval>().single.command as DecideApproval).decision, ApprovalDecision.allowOnce);
      link().reply<DecideApproval>(const Ok());
      expect(await first, isTrue);
      expect(chat.replyTo('a').busy, isTrue);
      expect(await decide('a'), isFalse);
      expect(sent<DecideApproval>(), hasLength(1));
    });

    test('提交时断线，重连后用同一个请求 ID 核对，确认后不再发', () async {
      await open([approval('a')]);
      final accepted = decide('a');
      await settle();
      link().drop();
      expect(await accepted, isFalse);
      expect(chat.replyTo('a').interrupted, isTrue);
      expect(await decide('a', ApprovalDecision.deny), isFalse);
      await settle();
      link().receive(welcome);
      await settle();
      final [first, second] = sent<DecideApproval>();
      expect(second.requestId, first.requestId);
      expect(second.command.toJson(), first.command.toJson());
      link().reply<DecideApproval>(const Ok());
      await settle();
      await reconnect();
      expect(sent<DecideApproval>(), hasLength(2));
    });

    test('断线期间已在别处处理，核对时不算出错，也不影响下一条', () async {
      await open([approval('a'), approval('b')]);
      decide('a').ignore();
      await settle();
      await reconnect();
      await fail<DecideApproval>('NotPending');
      expect((chat.replyTo('a').failure, chat.replyTo('a').done), (null, true));
      expect(chat.replyTo('b').busy, isFalse);
      expect({for (final item in sent<DecideApproval>()) (item.command as DecideApproval).approvalId}, {'a'});
    });

    test('被拒绝时留下原因，可以再试', () async {
      await open([approval('a')]);
      final accepted = decide('a');
      await settle();
      await fail<DecideApproval>('InternalError');
      expect(await accepted, isFalse);
      expect((chat.replyTo('a').failure as RequestFailed).isCode('InternalError'), isTrue);
      decide('a').ignore();
      expect(chat.replyTo('a').failure, isNull);
      expect(sent<DecideApproval>(), hasLength(2));
    });
  });

  group('提问', () {
    test('断线不丢已填内容，密文交上去后清掉', () async {
      await open([_question('q', secret: true)]);
      final reply = chat.replyTo('q')..update(() => chat.replyTo('q').text = ' 口令 ');
      await reconnect();
      expect(chat.replyTo('q').text, ' 口令 ');
      answer(' 口令 ').ignore();
      await settle();
      expect((sent<AnswerQuestion>().single.command as AnswerQuestion).answer.text, ' 口令 ');
      link().reply<AnswerQuestion>(const Ok());
      await settle();
      expect(reply.text, isEmpty);
      await receive(updated(2, _question('q', secret: true, status: 'answered')));
      expect(chat.replyTo('q').text, isEmpty);
    });

    test('回答超过一帧时不发送，保留内容，改短后可以再交', () async {
      await open([_question('q')]);
      final text = '长' * (400 * 1024);
      final reply = chat.replyTo('q')..update(() => chat.replyTo('q').text = text);
      expect(await answer(text), isFalse);
      expect((reply.busy, reply.text), (false, text));
      expect(reply.failure, isNotNull);
      answer('短').ignore();
      expect((sent<AnswerQuestion>().single.command as AnswerQuestion).answer.text, '短');
    });

    test('MCP 表单按字段类型提交，没填的可选字段省略，不是数字的由校验拦下', () {
      final form = McpForm.fromJson(const {
        'type': 'form',
        'serverName': 'docs',
        'fields': {
          'name': {'kind': 'string', 'label': '名称', 'required': true},
          'port': {'kind': 'integer', 'label': '端口'},
          'ratio': {'kind': 'number', 'label': '比例'},
          'force': {'kind': 'boolean', 'label': '覆盖', 'required': true},
          'env': {
            'kind': 'select',
            'label': '环境',
            'options': [
              {'id': 'prod', 'label': '生产'},
            ],
          },
          'tags': {
            'kind': 'multiSelect',
            'label': '标签',
            'options': [
              {'id': 'x', 'label': '标签一'},
            ],
          },
          'memo': {'kind': 'string', 'label': '备注'},
        },
      });
      expect(
        formContent(form, {
          'name': '名称',
          'port': ' 8 ',
          'ratio': '0.5',
          'force': false,
          'env': 'prod',
          'tags': ['x'],
          'memo': '',
        }),
        {
          'name': '名称',
          'port': 8,
          'ratio': 0.5,
          'force': false,
          'env': 'prod',
          'tags': ['x'],
        },
      );
      expect(formContent(form, {'name': '', 'port': '', 'tags': <String>[]}), {'name': ''});
      expect((formContent(form, {'ratio': 'abc'})['ratio']! as double).isNaN, isTrue);
    });

    test('只打开不夹带用户名的 HTTP(S) 网址', () {
      expect(safeUrl('https://example.com/login?state=abc')?.host, 'example.com');
      for (final url in [
        'https://example.com@evil.test/',
        'javascript:alert(1)',
        'file:///a',
        'tenon://session/s',
        'https://',
      ]) {
        expect(safeUrl(url), isNull, reason: url);
      }
    });
  });

  group('提问卡', () {
    List<Object?> results() =>
        ((sent<SendTurn>().last.command as SendTurn).answers!.toJson()['results']! as List).cast<Object?>();

    test('按推荐时只补没答的，自己输入没写内容算没答，换选项后写过的话还在', () async {
      final item = batch('q');
      await open([item]);
      chat
        ..pick(item, 0, (_) => const BatchPick(choice: 1))
        ..pick(item, 1, (_) => const BatchPick(choice: BatchPick.own));
      expect(chat.batch.value!.answered, 1);
      chat.sendBatch(item, recommended: true).ignore();
      expect(results(), [
        {'option': 1},
        {'option': 0},
      ]);
      await fail<SendTurn>('TurnBusy');
      chat
        ..pick(item, 1, (_) => const BatchPick(choice: BatchPick.own, text: ' 财务 '))
        ..sendBatch(item).ignore();
      expect(results().last, {'text': '财务'});
    });

    test('发出后到卡片更新前不能改也不能再发', () async {
      final item = batch('q');
      await open([item]);
      chat
        ..pick(item, 0, (_) => const BatchPick(choice: 1))
        ..sendBatch(item).ignore();
      link().reply<SendTurn>(turn('t2', ExecutionStatus.running));
      await settle();
      chat
        ..pick(item, 0, (_) => const BatchPick(choice: 0))
        ..sendBatch(item, recommended: true).ignore();
      expect(chat.batch.value!.picks.first.choice, 1);
      expect(sent<SendTurn>(), hasLength(1));
      expect(sent<SteerTurn>(), isEmpty);
    });

    for (final rejected in [false, true]) {
      test('回答${rejected ? '被拒绝' : '被接受'}前后离开，卡片恢复等待后重新打开时填回来', () async {
        final item = batch('q');
        await open([item], running: 't');
        chat
          ..pick(item, 0, (_) => const BatchPick(choice: 1))
          ..pick(item, 1, (_) => const BatchPick(choice: BatchPick.own, text: '财务'))
          ..sendBatch(item).ignore();
        await settle();
        await receive(
          updated(
            2,
            batch(
              'q',
              status: QuestionBatchItemStatus.answered,
              results: const [
                BatchResult(option: 1),
                BatchResult(text: '财务'),
              ],
            ),
          ),
        );
        expect(chat.batch.value, isNull);
        chat.close();
        if (rejected) {
          await fail<SteerTurn>('SteerUnconfirmed');
        } else {
          link().reply<SteerTurn>(turn('t', ExecutionStatus.running));
        }
        await settle();

        chat.open();
        link().reply<GetSnapshot>(snapshot(4, [batch('q')]));
        await settle();
        expect(
          [for (final pick in chat.batch.value!.picks) (pick.choice, pick.text)],
          [(1, ''), (BatchPick.own, '财务')],
        );
        expect(chat.batchLocked, isFalse);
      });
    }
  });
}
