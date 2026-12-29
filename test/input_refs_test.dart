import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/message_input.dart';
import 'package:tenon_mobile/state/outbox.dart';
import 'package:tenon_mobile/ui/command_menu.dart';
import 'package:tenon_mobile/ui/session_links.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

void main() {
  final input = find.byType(TextField);
  final menu = find.byType(LookupList);
  Finder option(String label) => find.descendant(of: menu, matching: find.text(label));
  final long = '文字\n' * 22000;

  Future<FakeDesk> start(WidgetTester tester) async {
    tester.usePhone();
    return (await tester.runAsync(() {
        useRealNetwork();
        return FakeDesk.start();
      }))!
      ..collaboration = true
      ..fileSearch = true
      ..sessions = [session('s', title: '当前'), session('old', title: '旧对话')]
      ..runtimes = [runtime('r', harness: 'claude', steer: true)]
      ..items['s'] = [agent('a', '开始')]
      ..answer = (r) => switch (r.command) {
        SearchFiles() => Response(
          requestId: r.requestId,
          result: const FileMatches(paths: []),
        ),
        CreateSession() => Response(requestId: r.requestId, result: session('created')),
        _ => null,
      };
  }

  Future<void> type(WidgetTester tester, String text, {int? caret}) async {
    await tester.showKeyboard(input);
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: caret ?? text.length),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('当前项目优先，每台最多五条，排除自己、空对话和子 Agent，按 ID 选中并插话', (tester) async {
    final desk = await start(tester);
    desk
      ..entities['s'] = [turn('t', ExecutionStatus.running)]
      ..sessions.addAll([
        session('empty'),
        session('child', title: '子对话', parent: 's'),
        session('else', title: '外部', projectId: 'other', updatedAt: 900),
        session('Recent', title: '登录   重构 [Attached: a.txt]', updatedAt: 100),
        for (var i = 1; i <= 4; i++) session('c$i', title: '条目$i', createdAt: i),
      ]);
    final computers = await tester.openChat([desk], find.text('开始'));
    await type(tester, '@');
    final rows = tester.widget<LookupList>(menu).rows;
    expect(rows.map((r) => (r.id as (Object, String)).$2), ['Recent', 'c4', 'c3', 'c2', 'c1']);
    await type(tester, '参考 @rEc');
    await tester.tapOn(option('登录 重构'));
    final chat = computers.all.first.conversation('s');
    expect(chat.draft.text, '参考 @登录 重构 ');
    await type(tester, '参考 @登录 重构 @登录');
    expect(option('登录 重构'), findsNothing);
    await type(tester, '参考 @登录 重构 继续');
    await tester.pressEnter();
    await tester.waitFor(() => desk.commands.whereType<SteerTurn>().isNotEmpty);
    final sent = desk.commands.whereType<SteerTurn>().single;
    expect(sent.references, ['Recent']);
    expect(sent.text, '参考 @登录 重构 继续');
    expect(sent.remoteReferences, isNull);
  });

  testWidgets('跨机只列双方连得上的已登记项目，带电脑和标题发送，已发标签能打开对应电脑的对话', (tester) async {
    final desk = await start(tester);
    final other = (await tester.runAsync(() => FakeDesk.start(name: '客厅')))!
      ..sessions = [session('remote-id', title: '重试逻辑'), session('scratch', title: '临时', projectId: 'tmp')]
      ..items['remote-id'] = [agent('a', '对面内容')];
    final peer = other.host.peerId;
    var reachable = false;
    desk
      ..remoteProjects = true
      ..answer = (r) => switch (r.command) {
        ListRemoteProjects() => Response(
          requestId: r.requestId,
          result: RemoteProjects(
            computers: [RemoteComputer(peerId: peer, name: '客厅', state: reachable ? .online : .offline, projects: [])],
          ),
        ),
        SearchFiles() => Response(
          requestId: r.requestId,
          result: const FileMatches(paths: []),
        ),
        _ => null,
      };
    await tester.openChat([desk, other], find.text('开始'));
    await type(tester, '@');
    await tester.waitFor(() => desk.commands.whereType<ListRemoteProjects>().isNotEmpty);
    expect(option('重试逻辑'), findsNothing);
    reachable = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.show(option('重试逻辑'));
    expect(option('临时'), findsNothing);
    await tester.tapOn(option('重试逻辑'));
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    final sent = desk.commands.whereType<SendTurn>().single;
    expect(sent.references, isNull);
    expect(sent.remoteReferences!.single.toJson(), {'peerId': peer, 'sessionId': 'remote-id', 'title': '重试逻辑'});
    desk.emit(
      added(
        2,
        UserMessageItem.fromJson({
          ...user('u', '参考 @重试逻辑').toJson(),
          'references': ['old'],
          'remoteReferences': [sent.remoteReferences!.single.toJson()],
        }),
      ),
    );
    await tester.show(find.byType(SessionLinks));
    expect(find.text('@旧对话'), findsOneWidget);
    expect(find.textContaining('remote-id'), findsNothing);
    await tester.tapOn(find.text('@重试逻辑 · 客厅'));
    await tester.show(find.text('对面内容'));
  });

  testWidgets('按会话找文件，换词取消上次查找，迟到的结果不能替换新路径，插入时保留后文', (tester) async {
    final desk = await start(tester);
    final computers = await tester.openChat([desk], find.text('开始'));
    final answer = desk.host.onMessage!;
    final reads = <Request>[];
    desk.host.onMessage = (message, reply) {
      if (message is Request && message.command is SearchFiles) {
        reads.add(message);
      } else {
        answer(message, reply);
      }
    };
    await type(tester, '@abc');
    await tester.pump(const Duration(milliseconds: 100));
    expect(reads, isEmpty);
    await tester.waitFor(() => reads.isNotEmpty);
    await type(tester, '看 @NEW 结尾', caret: 6);
    await tester.waitFor(() => reads.length == 2 && desk.cancelled.contains(reads.first.requestId));
    expect(reads.last.command.toJson(), {'type': 'SearchFiles', 'sessionId': 's', 'query': 'NEW', 'limit': 20});
    void respond(Request r, String path) => desk.send(
      Response(
        requestId: r.requestId,
        result: FileMatches(paths: [path]),
      ),
    );
    respond(reads.last, 'src/new.txt');
    await tester.show(option('new.txt'));
    respond(reads.first, 'wrong.txt');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    expect(option('wrong.txt'), findsNothing);
    await tester.tapOn(option('new.txt'));
    final draft = computers.all.first.conversation('s').draft;
    expect(draft.text, '看 src/new.txt 结尾');
    expect(draft.hasMentions, isFalse);
  });

  testWidgets('文件查找失败有提示，继续输入能重试，查无结果收起', (tester) async {
    final desk = await start(tester);
    final answer = desk.answer;
    desk.answer = (r) => r.command is SearchFiles && (r.command as SearchFiles).query == 'err'
        ? Error(
            requestId: r.requestId,
            error: const CommandError(code: 'InternalError', message: 'failed'),
          )
        : answer!(r);
    await tester.openChat([desk], find.text('开始'));
    await type(tester, '@err');
    await tester.show(find.text('暂时没能查找文件'));
    await type(tester, '@error');
    await tester.waitFor(() => desk.commands.whereType<SearchFiles>().length == 2);
    await tester.waitFor(() => tester.getSize(menu).height == 0);
    expect(find.text('暂时没能查找文件'), findsNothing);
  });

  for (final (relay, reason) in [(true, '基础中继不能查找文件'), (false, '更新电脑上的 Tenon 后才能查找文件')]) {
    testWidgets('$reason，不发查找命令', (tester) async {
      final desk = await start(tester);
      desk
        ..relayTier = relay ? RelayTier.ordinary : null
        ..fileSearch = false;
      await tester.openChat([desk], find.text('开始'));
      await type(tester, '@不存在');
      await tester.show(find.text(reason));
      await tester.pump(const Duration(milliseconds: 300));
      expect(desk.commands.whereType<SearchFiles>(), isEmpty);
    });
  }

  testWidgets('新建页按项目找文件，选择无项目后停止查找，第一条带引用和粘贴的文字附件', (tester) async {
    final desk = await start(tester);
    final computers = await tester.pairWith([desk]);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      await tester.runAsync(desk.host.close);
    });
    await tester.pumpWidget(TenonApp(computers));
    final computer = computers.all.single;
    await tester.waitFor(() => computer.sessions != null);
    await tester.tapOn(find.byTooltip('新对话'));
    final task = computer.newTask;
    await tester.waitFor(() => task.runtimes != null);
    await type(tester, '@read');
    await tester.waitFor(() => desk.commands.whereType<SearchFiles>().isNotEmpty);
    final search = desk.commands.whereType<SearchFiles>().single;
    expect(search.projectId, 'p');
    expect(search.sessionId, isNull);
    task.pickProject(null);
    await tester.show(find.text('选择项目后才能查找文件'));
    await type(tester, '@旧');
    await tester.tapOn(option('旧对话'));
    await type(tester, '@旧对话 $long');
    await tester.waitFor(() => task.uploads.files.isNotEmpty && task.uploads.ready);
    expect(task.text.text, '@旧对话 ');
    final file = task.uploads.files.single;
    expect(file.name, '长文字.txt');
    expect(utf8.decode(file.bytes), long);
    // 两次粘贴都不长，合起来超出时也要能转换。
    final half = 'x' * (maxTextBytes ~/ 2 + 1);
    await type(tester, '@旧对话 $half');
    expect(find.text('转为附件'), findsNothing);
    await type(tester, '@旧对话 $half$half');
    expect(find.text('转为附件'), findsOneWidget);
    await type(tester, '@旧对话 ');
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    final sent = desk.commands.whereType<SendTurn>().single;
    expect(sent.attachments, [file.id]);
    expect(sent.references, ['old']);
    expect(sent.text, '@旧对话');
  });

  test('长文字按 UTF-8 字节判断，旧队列仍可读取', () {
    expect(isLongText('汉' * (maxTextBytes ~/ 3)), isFalse);
    expect(isLongText('${'汉' * (maxTextBytes ~/ 3)}a'), isTrue);
    final item = Queued.fromJson({'id': 'old', 'text': '之前的', 'files': [], 'partners': []}, 's');
    expect(item.mentions, isEmpty);
    expect((item.command('s', null, null) as SendTurn).text, '之前的');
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
    expect(first.mentions, [there]);
    final second = input();
    edit(second, '@同名 和 ', 6);
    expect(second.mentions, [here]);
    // 逐字删除，文字相同也按光标认。
    final twice = MessageInput(text: '@同名@同名', mentions: const [here, there]);
    edit(twice, '@同名', 0);
    expect(twice.mentions, [there]);

    // 在前面再选一个同名的，也排在前面。
    final third = MessageInput(text: '@ @同名 ', mentions: const [there])..mention(here, 0);
    edit(third, '@同名 @同名 ', 4);
    expect(third.mentions, [here, there]);
    third.forget(there);
    expect(third.text, '@同名  ');
    expect(third.mentions, [here]);
    third.text = '';
    expect(third.mentions, isEmpty);
  });

  testWidgets('写到超限后拦住发送，转成附件保留引用，排队撤回时附件和引用回到输入框', (tester) async {
    final desk = await start(tester);
    desk
      ..entities['s'] = [turn('t', ExecutionStatus.running)]
      ..steerReferences = false;
    final computers = await tester.openChat([desk], find.text('开始'));
    final chat = computers.all.first.conversation('s');
    await type(tester, '@旧');
    await tester.tapOn(option('旧对话'));
    final body = '@旧对话 $long';
    chat.draft.text = body;
    expect(chat.canSend, isFalse);
    await chat.send();
    expect(chat.box.items, isEmpty);
    await tester.tapOn(find.text('转为附件'));
    await tester.waitFor(() => chat.uploads.ready);
    final file = chat.uploads.files.single;
    expect(utf8.decode(file.bytes), body);
    expect(chat.draft.text, '@旧对话 ');
    await chat.send();
    expect(desk.commands.whereType<SteerTurn>(), isEmpty);
    chat.draft.text = '下一句';
    chat.remove(chat.box.items.single, edit: true);
    expect(chat.draft.text, '@旧对话\n下一句');
    expect(chat.draft.mentions.single.id, 'old');
    expect(chat.uploads.files.single.id, file.id);
    chat.draft.text = '下一句';
    expect(chat.draft.mentions, isEmpty);
  });

  testWidgets('收不了附件时保留长文字，按 Enter 不发送，仍可继续聊天', (tester) async {
    final desk = await start(tester);
    desk.attachments = false;
    final computers = await tester.openChat([desk], find.text('开始'));
    final chat = computers.all.first.conversation('s');
    await type(tester, long);
    await tester.show(find.textContaining('收不了照片和文件'));
    await tester.pressEnter();
    expect(chat.draft.text, long);
    expect(chat.canSend, isFalse);
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    expect(computers.all.single.status, ConnectionStatus.open);
    await type(tester, '短消息');
    await tester.pressEnter();
    await tester.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    expect(desk.commands.whereType<SendTurn>().single.text, '短消息');
  });

  testWidgets('旧队列超出一帧的文字退回输入框，连接保持正常', (tester) async {
    final desk = await start(tester);
    final computers = await tester.openChat([desk], find.text('开始'));
    final chat = computers.all.first.conversation('s');
    final huge = long * 8;
    final item = Queued(id: 'legacy', text: huge, files: const [], partners: const []);
    chat.box.items.add(item);
    await tester.waitFor(() => chat.canPost(item));
    chat.sendNow(item);
    await tester.waitFor(() => chat.box.items.isEmpty);
    expect(chat.draft.text, huge);
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    expect(computers.all.first.status, ConnectionStatus.open);
    chat.draft.clear();
  });

  testWidgets('带本机与跨机引用、附件的队列重启后按原 ID 和原内容发出', (tester) async {
    final desk = await start(tester);
    desk
      ..remoteProjects = true
      ..entities['s'] = [turn('t', ExecutionStatus.running)];
    final computers = await tester.openChat([desk], find.text('开始'));
    final chat = computers.all.first.conversation('s');
    chat.draft
      ..mentions = const [SessionMention('old', '旧对话'), SessionMention('far', '远端', peerId: 'peer')]
      ..text = '参考 @旧对话 @远端';
    chat.uploads.addText(long, '长文字');
    await tester.waitFor(() => chat.uploads.ready);
    final file = chat.uploads.files.single;
    await chat.send(queue: true);
    final id = chat.box.items.single.id;
    chat.draft
      ..mentions = const [SessionMention('old', '旧对话')]
      ..text = '还没发 @旧对话';
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
    computers.all.single.client.close();
    Request? sent;
    desk
      ..sessions = [session('s', title: '当前'), session('old', title: '已改名')]
      ..entities['s'] = [turn('t', ExecutionStatus.completed)]
      ..answer = (r) {
        if (r.command is SendTurn) sent = r;
        return null;
      };
    final again = (await tester.runAsync(Computers.load))!;
    addTearDown(again.dispose);
    await tester.waitFor(() => sent != null);
    final draft = again.all.single.conversation('s').draft;
    expect(draft.text, '还没发 @旧对话');
    expect(draft.mentions.single.title, '旧对话');
    expect(sent!.requestId, id);
    final message = sent!.command as SendTurn;
    expect(message.text, '参考 @旧对话 @远端');
    expect(message.attachments, [file.id]);
    expect(message.references, ['old']);
    expect(message.remoteReferences!.single.toJson(), {'sessionId': 'far', 'peerId': 'peer', 'title': '远端'});
    expect(desk.commands.whereType<SendTurn>(), hasLength(1));
  });

  testWidgets('新建页保存已上传和上传中的长文字，重启后按原 ID 续传，电脑清掉的也能补上', (tester) async {
    final desk = await start(tester);
    final computers = await tester.openChat([desk], find.text('开始'));
    final task = computers.all.single.newTask;
    task.text
      ..mentions = const [SessionMention('old', '旧对话')]
      ..text = '@旧对话 ';
    task.uploads.addText(long, '长文字');
    await tester.waitFor(() => task.uploads.ready);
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
    final ids = task.uploads.files.map((f) => f.id).toList();
    await tester.waitFor(() => interrupted != null);
    expect(interrupted!.attachmentId, ids.last);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox());
    computers.all.single.client.close();
    desk.host.onMessage = answer;
    final again = (await tester.runAsync(Computers.load))!;
    addTearDown(again.dispose);
    final restored = again.all.single.newTask;
    expect(restored.text.mentions.single.id, 'old');
    expect(restored.uploads.files.map((f) => f.id), ids);
    expect(restored.uploads.files.last.name, '长文字 2.txt');
    await tester.waitFor(() => restored.uploads.ready);
    final requests = desk.commands.whereType<UploadAttachment>();
    expect(requests.map((r) => r.attachmentId), [ids.first, ...ids]);
    expect(utf8.decode(base64Decode(requests.elementAt(1).data)), long);
    expect(requests.last.toJson(), interrupted!.toJson());
    expect(utf8.decode(base64Decode(requests.last.data)), '下一段$long');
  });

  testWidgets('横屏键盘和两倍字号，列表在输入框上方且可点选', (tester) async {
    final desk = await start(tester);
    final computers = await tester.openChat([desk], find.text('开始'));
    tester.view
      ..physicalSize = const Size(844 * 3, 390 * 3)
      ..viewInsets = const FakeViewPadding(bottom: 180 * 3);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await type(tester, '@旧');
    final row = find.ancestor(of: option('旧对话'), matching: find.byType(InkWell)).first;
    expect(tester.getSize(row).height, greaterThanOrEqualTo(44));
    expect(tester.getBottomLeft(menu).dy, lessThanOrEqualTo(tester.getTopLeft(input).dy));
    await tester.ensureVisible(option('旧对话'));
    await tester.tapOn(option('旧对话'));
    final chat = computers.all.first.conversation('s');
    expect(chat.draft.mentions.single.id, 'old');
    await type(tester, '@旧对话 $long');
    await tester.waitFor(() => chat.uploads.files.isNotEmpty && chat.uploads.ready);
    expect(utf8.decode(chat.uploads.files.single.bytes), long);
  });
}
