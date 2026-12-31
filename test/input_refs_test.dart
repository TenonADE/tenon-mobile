import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/drafts.dart';
import 'package:tenon_mobile/state/message_input.dart';
import 'package:tenon_mobile/state/outbox.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('长文字按 UTF-8 字节判断，旧队列仍可读取', () {
    expect(isLongText('汉' * (maxTextBytes ~/ 3)), isFalse);
    expect(isLongText('${'汉' * (maxTextBytes ~/ 3)}a'), isTrue);
    final item = Queued.fromJson({'id': 'old', 'text': '之前的', 'files': [], 'partners': []}, 's');
    expect(item.mentions, isEmpty);
    expect((item.command('s', null, null) as SendTurn).text, '之前的');
  });

  test('恢复旧输入和队列时只移除旧笔记引用，保留正文、请求 ID 和其他引用', () async {
    useRealNetwork();
    final vault = (await pairAll([await FakeDesk.start()])).vault;
    const text = '请看 @旧笔记 和 @计划';
    const old = {'kind': 'note', 'title': '旧笔记', 'id': 'n'};
    const todo = {'kind': 'todo', 'title': '计划', 'id': 't'};
    const draft = {
      'text': text,
      'partners': [],
      'mentions': [old, todo],
    };
    await vault.saveDrafts(
      jsonEncode({
        'host': {
          's': {
            ...draft,
            'queue': [
              {...draft, 'id': 'q'},
              for (final type in ['SendTurn', 'SteerTurn'])
                {
                  ...draft,
                  'id': type,
                  'sent': {
                    'type': type,
                    'sessionId': 's',
                    'text': text,
                    if (type == 'SteerTurn') 'turnId': 'turn',
                    'resourceReferences': [
                      {'pluginId': 'workbench', ...old},
                      if (type == 'SteerTurn') {'pluginId': 'workbench', ...todo},
                    ],
                  },
                },
            ],
          },
        },
      }),
    );
    final drafts = await Drafts.load(vault);
    expect(drafts.of('host', 's')!.text, text);
    expect(drafts.of('host', 's')!.mentions.single.kind, 'todo');
    final items = drafts.box('host', 's').items;
    expect(items.map((q) => q.id), ['q', 'SendTurn', 'SteerTurn']);
    for (final item in items) {
      expect(item.mentions.single.kind, 'todo');
      expect(item.text, text);
    }
    expect(items.first.command('s', null, null).toJson()['resourceReferences'], [
      {'pluginId': 'workbench', ...todo},
    ]);
    expect(items[1].sent!.toJson(), {'type': 'SendTurn', 'sessionId': 's', 'text': text});
    expect(items.last.sent!.toJson()['resourceReferences'], [
      {'pluginId': 'workbench', ...todo},
    ]);
  });

  test('同名的对话按位置去掉，不留下已经删掉的那个', () {
    const here = SessionMention('a', '同名');
    const there = SessionMention('b', '同名', peerId: 'p');
    MessageInput input() => MessageInput(text: '@同名 和 @同名 ', mentions: const [here, there]);
    void edit(MessageInput input, String text, int caret) => input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
    );

    final first = input();
    edit(first, ' 和 @同名 ', 0);
    expect(first.mentions.map((m) => m.id), ['b']);
    final second = input();
    edit(second, '@同名 和 ', 6);
    expect(second.mentions.map((m) => m.id), ['a']);
    // 逐字删除，文字相同也按光标认。
    final twice = MessageInput(text: '@同名@同名', mentions: const [here, there]);
    edit(twice, '@同名', 0);
    expect(twice.mentions.map((m) => m.id), ['b']);

    // 在前面再选一个同名的，也排在前面。
    final third = MessageInput(text: '@ @同名 ', mentions: const [there]);
    third.edit(
      const TextEditingValue(text: '@同名 @同名 ', selection: TextSelection.collapsed(offset: 4)),
      picked: here.at(0),
    );
    expect(third.mentions.map((m) => m.id), ['a', 'b']);
    edit(third, '@同名  ', 4);
    expect(third.mentions.map((m) => m.id), ['a']);
    third.text = '';
    expect(third.mentions, isEmpty);
  });

  test('同名同 ID 的产物和对话独立，草稿、队列、追加发送都保留资源引用，卡片不受正文影响', () {
    const chat = SessionMention('a', '首页');
    const card = SessionMention.resource('todo', 't', '首页', pinned: true);
    final input = MessageInput(text: '@首页 @', mentions: const [card, chat])
      ..edit(
        const TextEditingValue(text: '@首页 @首页 ', selection: TextSelection.collapsed(offset: 8)),
        picked: const SessionMention.resource('artifact', 'a', '首页', deviceId: 'd').at(4),
      );
    expect(input.mentions.map((m) => (m.id, m.kind, m.deviceId, m.start)), [
      ('t', 'todo', null, null),
      ('a', null, null, 0),
      ('a', 'artifact', 'd', 4),
    ]);
    input.unpin();
    final queued = Queued(id: 'q', text: input.text, files: const [], partners: const [], mentions: input.mentions);
    final saved = Queued.fromJson(jsonDecode(jsonEncode(queued)), 's');
    expect((saved.mentions.last.artifact, saved.mentions.last.start), (true, 4));
    for (final turn in [null, 't']) {
      final json = saved.command('s', turn, null, deviceId: 'd').toJson();
      expect(json['references'], ['a']);
      expect(json['referenceTitles'], {'a': '首页'});
      expect(json['resourceReferences'], [
        {'pluginId': 'workbench', 'kind': 'artifact', 'id': 'a', 'title': '首页'},
      ]);
    }
    input.pin(card);
    input.value = const TextEditingValue(text: ' @首页 ', selection: TextSelection.collapsed(offset: 0));
    expect(input.mentions.map((m) => (m.kind, m.start)), [('todo', null), ('artifact', 1)]);
    input.keepMentions();
    expect((input.text, input.card, input.mentions.last.start), ('@首页 ', card, 0));
    input.clear();
    expect(input.mentions, isEmpty);
  });

  test('删除已选对话不会把引用转给手打的同名前缀', () {
    final input = MessageInput(text: '@登录 @登录重构', mentions: const [SessionMention('a', '登录')]);
    input.value = const TextEditingValue(text: '@登录重构', selection: TextSelection.collapsed(offset: 0));
    expect(input.mentions, isEmpty);
  });

  test('同名前缀按选中的位置着色，草稿恢复后仍能查找另一处手打的文字', () {
    const text = '  @登录重构 @登录重构 @登录';
    const refs = [SessionMention('a', '登录', start: 2), SessionMention('b', '登录重构', start: 8)];
    final input = MessageInput(text: text, mentions: readMentions(jsonDecode(jsonEncode({'mentions': refs}))));
    expect(input.mentions.map((m) => m.start), [2, 8]);
    const style = TextStyle(color: Color(0xff0000ff));
    final spans = markMentions(text, [], style, input.mentions);
    expect(spans.where((s) => s.style == style).map((s) => s.text), ['@登录', '@登录重构']);
    expect(spans.map((s) => s.text).join(), text);
    input.selection = TextSelection.collapsed(offset: text.length);
    expect(mentionAt(input)?.query, '登录');
    expect(input.trimmed.mentions.map((m) => m.start), [0, 6]);
  });

  test('已发送的本机和远端对话按原文定位，标题含空格、符号或相同前缀时保留完整范围', () {
    const text = '看 @发布计划，参考 @Tenon 产品展示 (1) 和 @发布。';
    const item = UserMessageItem(
      id: 'u',
      turnId: 't',
      status: 'completed',
      text: text,
      references: ['a', 'b'],
      referenceTitles: {'a': '发布', 'b': '发布计划'},
      remoteReferences: [RemoteSessionReferencesItem(sessionId: 'c', title: 'Tenon 产品展示 (1)', peerId: 'remote')],
    );
    final hits = sentMentions(text, item);
    expect(hits.map((m) => m.start), [text.lastIndexOf('@发布'), text.indexOf('@发布计划'), text.indexOf('@Tenon')]);
    expect(hits.last.peerId, 'remote');
  });

  test('标题不匹配、同名、重复文字、邮箱以及搭档或工作台同名时不猜跳转位置', () {
    const text = '看 @旧标题 @同名 @重复 @重复 test@邮件 @搭档 @工作台 @发布计划';
    const item = UserMessageItem(
      id: 'u',
      turnId: 't',
      status: 'completed',
      text: text,
      references: ['a', 'b', 'd', 'e', 'f', 'g', 'h'],
      referenceTitles: {'a': '新标题', 'b': '同名', 'd': '重复', 'e': '邮件', 'f': '搭档', 'g': '工作台', 'h': '发布'},
      remoteReferences: [RemoteSessionReferencesItem(sessionId: 'c', title: '同名', peerId: 'remote')],
      partners: [PartnerRef(id: 'p', name: '搭档')],
      resourceReferences: [ResourceReference(pluginId: 'workbench', kind: 'artifact', id: 'r', title: '工作台')],
    );
    expect(sentMentions(text, item).map((m) => m.start), everyElement(isNull));
  });

  test('工作台引用和对话一起定位，直接开始的待办保留卡片', () {
    const text = '对照 @首页 和 @需求，确认 @验收，参考 @原对话，另有 @独立';
    const item = UserMessageItem(
      id: 'u',
      turnId: 't',
      status: 'completed',
      text: text,
      references: ['a'],
      referenceTitles: {'a': '原对话'},
      resourceReferences: [
        ResourceReference(pluginId: 'workbench', kind: 'todo', id: 't', title: '验收'),
        ResourceReference(pluginId: 'workbench', kind: 'artifact', id: 'n', title: '需求'),
        ResourceReference(
          pluginId: 'workbench',
          kind: 'artifact',
          id: 'a',
          title: '首页',
          source: ResourceSource(deviceId: 'other', name: '电脑 B'),
        ),
        ResourceReference(pluginId: 'workbench', kind: 'todo', id: 'p', title: '独立', start: true),
      ],
    );
    final refs = sentMentions(text, item);
    expect(refs.map((r) => r.start), [
      text.indexOf('@原对话'),
      text.indexOf('@验收'),
      text.indexOf('@需求'),
      text.indexOf('@首页'),
      null,
    ]);
    expect(refs[3].deviceId, 'other');
    expect(refs.last.pinned, isTrue);
  });

  test('聊笔记时保留独立卡片，不匹配手打的同名文字', () {
    const item = UserMessageItem(
      id: 'u',
      turnId: 't',
      status: 'completed',
      text: '看看 @首页',
      resourceReferences: [
        ResourceReference(pluginId: 'workbench', kind: 'artifact', id: 'n', title: '首页', card: true),
      ],
    );
    final ref = sentMentions(item.text, item).single;
    expect((ref.pinned, ref.start), (true, null));
    final linked = UserMessageItem.fromJson({
      ...item.toJson(),
      'references': ['a'],
      'referenceTitles': {'a': '首页'},
    });
    expect(sentMentions(linked.text, linked).map((m) => m.start), [3, null]);
  });

  test('改名后仍链接选中的标题，手打的新标题保持原文', () {
    const text = '把 @标题 A 改成 @标题 B，参考 @远端';
    const item = UserMessageItem(
      id: 'u',
      turnId: 't',
      status: 'completed',
      text: text,
      references: ['a'],
      referenceTitles: {'a': '标题 A'},
      remoteReferences: [RemoteSessionReferencesItem(sessionId: 'b', title: '远端', peerId: 'peer')],
    );
    final refs = sentMentions(text, item);
    expect((refs.first.id, refs.first.title, refs.first.start), ('a', '标题 A', text.indexOf('@标题 A')));
    expect(refs.last.start, text.indexOf('@远端'));
  });

  group('在真实连接上', () {
    final long = '文字\n' * 22000;
    late FakeDesk desk;
    late Computers computers;

    Future<Conversation> open({bool running = false}) async {
      useRealNetwork();
      desk = await FakeDesk.start();
      desk
        ..collaboration = true
        ..remoteProjects = true
        ..sessions = [session('s'), session('old', title: '旧对话')]
        ..runtimes = [runtime('r', harness: 'claude', steer: true)]
        ..entities['s'] = [if (running) turn('t', ExecutionStatus.running)]
        ..items['s'] = [agent('a', '开始')];
      computers = await pairAll([desk]);
      return openSession(computers, desk);
    }

    Iterable<C> sent<C extends Command>() => desk.commands.whereType<C>();

    /// 写到磁盘后断开，按重启再读一次。
    Future<Computers> restart() async {
      computers.pause();
      await settle();
      computers.all.single.client.close();
      final again = await Computers.load();
      addTearDown(again.dispose);
      return again;
    }

    test('超限的文字不发送，转成附件保留引用，排队退回时附件和引用回到输入框', () async {
      final chat = await open(running: true);
      desk.steerReferences = false;
      final body = '文字 @旧对话 $long';
      chat.draft
        ..mentions = const [SessionMention('old', '旧对话')]
        ..text = body;
      expect(chat.canSend, isFalse);
      await chat.send();
      expect((chat.draft.text, chat.box.items.length), (body, 0));

      chat.uploads.addText(body, '长文字');
      chat.draft.keepMentions();
      expect(chat.draft.mentions.single.start, 0);
      await until(() => chat.uploads.ready);
      final file = chat.uploads.files.single;
      expect(utf8.decode(file.bytes), body);
      await chat.send(queue: true);
      chat.draft
        ..mentions = const [SessionMention('far', '远端', peerId: 'peer')]
        ..text = '下一句 @远端';
      chat.remove(chat.box.items.single, edit: true);
      expect(chat.draft.text, '@旧对话\n下一句 @远端');
      expect(chat.draft.mentions.map((m) => (m.id, m.start)), [('old', 0), ('far', 9)]);
      expect(chat.uploads.files.single.id, file.id);
    });

    test('旧队列超出一帧的文字退回输入框，连接保持正常', () async {
      final chat = await open();
      final huge = long * 8;
      final item = Queued(id: 'legacy', text: huge, files: const [], partners: const []);
      chat.box.items.add(item);
      expect(chat.canPost(item), isTrue);
      chat.sendNow(item);
      await until(() => chat.box.items.isEmpty);
      expect(chat.draft.text, huge);
      expect(sent<SendTurn>(), isEmpty);
      expect(computers.all.single.status, ConnectionStatus.open);
    });

    test('带本机与跨机引用、附件的队列重启后按原 ID 和原内容发出，草稿里的引用还在', () async {
      final chat = await open(running: true);
      chat.draft
        ..mentions = const [SessionMention('old', '旧对话'), SessionMention('far', '远端', peerId: 'peer')]
        ..text = '参考 @旧对话 @远端';
      chat.uploads.addText(long, '长文字');
      await until(() => chat.uploads.ready);
      final file = chat.uploads.files.single;
      await chat.send(queue: true);
      final id = chat.box.items.single.id;
      chat.draft
        ..mentions = const [SessionMention('old', '旧对话')]
        ..partners = const [PartnerRef(id: 'review', name: '代码审查')]
        ..text = '还没发 @旧对话 @代码审查';
      Request? request;
      desk
        ..sessions = [session('s'), session('old', title: '已改名')]
        ..entities['s'] = [turn('t', ExecutionStatus.completed)]
        ..answer = (message) {
          if (message.command is SendTurn) request = message;
          return null;
        };
      final again = await restart();
      await until(() => request != null);
      final draft = again.all.single.conversation('s').draft;
      expect(draft.text, '还没发 @旧对话 @代码审查');
      expect(draft.mentions.single.title, '旧对话');
      expect(draft.mentions.single.start, 4);
      expect(draft.partners.single.id, 'review');
      expect(request!.requestId, id);
      final message = request!.command as SendTurn;
      expect(message.text, '参考 @旧对话 @远端');
      expect(message.attachments, [file.id]);
      expect(message.references, ['old']);
      expect(message.referenceTitles, {'old': '旧对话'});
      expect(message.remoteReferences!.single.toJson(), {'sessionId': 'far', 'peerId': 'peer', 'title': '远端'});
      expect(sent<SendTurn>(), hasLength(1));
    });

    test('新建页已上传和上传中的长文字，重启后按原 ID 续传', () async {
      await open();
      final task = computers.all.single.newTask;
      task.text
        ..mentions = const [SessionMention('old', '旧对话')]
        ..text = '@旧对话 ';
      task.uploads.addText(long, '长文字');
      await until(() => task.uploads.ready);
      final answer = desk.host.onMessage!;
      UploadAttachment? interrupted;
      desk.host.onMessage = (message, reply) {
        if (message case Request(command: final UploadAttachment chunk)) {
          interrupted = chunk;
          return;
        }
        answer(message, reply);
      };
      task.uploads.addText('下一段$long', '长文字');
      final ids = [for (final file in task.uploads.files) file.id];
      await until(() => interrupted != null);
      expect(interrupted!.attachmentId, ids.last);
      desk.host.onMessage = answer;
      final restored = (await restart()).all.single.newTask;
      expect(restored.text.mentions.single.id, 'old');
      expect([for (final file in restored.uploads.files) file.id], ids);
      expect(restored.uploads.files.last.name, '长文字 2.txt');
      await until(() => restored.uploads.ready);
      expect(sent<UploadAttachment>().last.toJson(), interrupted!.toJson());
    });

    test('这一轮不能派活时改为排队，下一轮带上 @ 的搭档；删掉名字就不带', () async {
      final chat = await open(running: true);
      desk.answer = (request) => request.command is SteerTurn
          ? Error(
              requestId: request.requestId,
              error: const CommandError(code: 'TurnBusy', message: 'This turn cannot delegate'),
            )
          : null;
      const partners = [PartnerRef(id: 'review', name: '代码审查'), PartnerRef(id: 'test', name: '跑测试')];
      chat.draft
        ..partners = partners
        ..text = '@代码审查 @跑测试 看看';
      chat.draft.text = '@代码审查 看看';
      await chat.send();
      expect(chat.draft.text, isEmpty);
      expect(chat.box.items, hasLength(1));
      desk
        ..answer = null
        ..emit(ended(2, 't'));
      await until(() => sent<SendTurn>().isNotEmpty);
      expect(sent<SendTurn>().single.partners!.single.id, 'review');
    });
  });
}
