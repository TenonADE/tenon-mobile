import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/computer.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/message_input.dart';
import 'package:tenon_mobile/state/notes.dart';
import 'package:tenon_mobile/state/outbox.dart';
import 'package:tenon_mobile/state/todos.dart';
import 'package:tenon_mobile/state/workbench_undo.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'artifacts_test.dart' show plugin;
import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

const start = SessionMention.resource('todo', 'a', 'A', pinned: true);
const article = SessionMention.resource('note', 'n', '文章', pinned: true);

TodoSummary todo(String id, {TodoStatus status = TodoStatus.pending, int updated = 1}) => TodoSummary(
  id: id,
  title: id.toUpperCase(),
  status: status,
  sessions: const [],
  createdAt: 1,
  updatedAt: updated,
  completedAt: status == TodoStatus.completed ? updated : null,
);

const note = NoteSummary(
  id: 'n',
  title: '文章',
  kind: NoteKind.markdown,
  imageCount: 0,
  totalBytes: 1,
  projects: [],
  sessions: [],
  createdAt: 1,
  updatedAt: 1,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesk desk;
  late Computer c;
  late Computers computers;
  late Map<String, TodoSummary> todos;
  late Map<String, NoteSummary> notes;
  final sent = <Request>[];

  setUp(() async {
    useRealNetwork();
    sent.clear();
    todos = {
      for (final id in ['a', 'b', 'c']) id: todo(id),
    };
    notes = {'n': note};
    desk = await FakeDesk.start();
    desk
      ..settings = const PeerFeatures(workbench: true)
      ..runtimes = [runtime('r', steer: true)]
      ..sessions = [session('s')]
      ..answer = (request) {
        final command = request.command;
        if (command is SendTurn || command is SteerTurn) sent.add(request);
        if (command is DeleteTodo) todos.remove(command.todoId);
        if (command is DeleteNote) notes.remove(command.noteId);
        final result = switch (command) {
          ListPlugins() => PluginList(plugins: [plugin('workbench', enabled: true)]),
          ListTodos() => TodoList(todos: todos.values.toList()),
          ListNotes() => NoteList(notes: notes.values.toList()),
          CreateSession() => session('s'),
          SendTurn() => turn('t', ExecutionStatus.running),
          UpdateTodo() => TodoResult(
            todo: todos[command.todoId] = todo(command.todoId, status: command.status!, updated: 6),
          ),
          _ => null,
        };
        return result == null ? null : Response(requestId: request.requestId, result: result);
      };
  });

  Future<void> connect({bool two = false}) async {
    computers = await pairAll([desk, if (two) await FakeDesk.start()]);
    c = computers.all.first;
    await until(() => c.todosEnabled && !c.loadingTodos && !c.loadingNotes);
  }

  test('挂卡片与普通草稿分开，全局不借用上次项目，待办可空发，笔记必须写话', () async {
    await connect();
    c.newTask
      ..pickProject('p')
      ..text.text = '别的事';
    final task = c.resourceTask(start)..attach(start, null);
    await task.load();
    expect(task.projectId, isNull);
    expect(task.ready, isTrue);
    task.text.text = '补充';
    task.text.text = '';
    expect(task.text.card, start);
    task.text.forget(start);
    expect(task.ready, isFalse);
    task.attach(article, 'p');
    expect(task.projectId, 'p');
    expect(task.text.canSubmit(true), isFalse);
    expect(task.ready, isFalse);
    task.attach(article, 'p', prompt: '整理成待办');
    expect(task.ready, isTrue);
    expect(sent, isEmpty);
    await task.start();
    await until(() => sent.isNotEmpty);
    final message = sent.single.command as SendTurn;
    expect(message.text, '整理成待办');
    expect(message.resourceReferences!.single.toJson(), {
      'pluginId': 'workbench',
      'kind': 'note',
      'id': 'n',
      'title': '文章',
    });
    expect(c.newTask.text.text, '别的事');
  });

  test('卡片在别处完成、删除或插件关闭，草稿不能再建对话', () async {
    await connect();
    final task = c.resourceTask(start)..attach(start, null);
    await task.load();
    desk.send(
      TodoUpdated(
        todoId: 'a',
        todo: todo('a', status: TodoStatus.completed, updated: 2),
      ),
    );
    await until(() => c.todos['a']?.status == TodoStatus.completed);
    expect(task.ready, isFalse);
    task.attach(article, null, prompt: '总结');
    expect(task.ready, isTrue);
    desk.send(const NoteUpdated(noteId: 'n'));
    await until(() => c.notes.isEmpty);
    expect(task.ready, isFalse);
    task.attach(const SessionMention.resource('todo', 'b', 'B', pinned: true), null);
    expect(task.ready, isTrue);
    desk.send(PluginUpdated(pluginId: 'workbench', plugin: plugin('workbench')));
    await until(() => !c.todosEnabled);
    expect(task.ready, isFalse);
    expect(task.text.card?.id, 'b');
    expect(await task.start(), isNull);
  });

  test('选到另一台电脑不能建会话，切回原电脑才发出首句', () async {
    await connect(two: true);
    final task = c.resourceTask(start)..attach(start, 'p');
    await task.load();
    expect(await task.start(target: computers.all.last), isNull);
    expect(task.text.card, start);
    expect(desk.commands.whereType<CreateSession>(), isEmpty);
    await task.start(target: c);
    await until(() => sent.isNotEmpty);
    expect(desk.commands.whereType<CreateSession>().single.projectId, 'p');
    expect((sent.single.command as SendTurn).resourceReferences!.single.start, isTrue);
  });

  test('笔记优先当前筛选，其次最近聊过的关联项目，无匹配就无项目', () async {
    await connect();
    final device = c.host.deviceId;
    final project = Project(id: 'x', deviceId: device, name: 'X', path: '/x');
    c.projects = [...c.projects, project];
    c.sessions = [session('s'), session('x', projectId: 'x'), session('removed', projectId: 'gone')];
    final value = NoteSummary.fromJson({
      ...note.toJson(),
      'projects': [for (final p in c.projects) noteProject(c, p).toJson()],
      'sessions': [
        for (final (id, at) in [('x', 5), ('removed', 9), ('s', 1)])
          WorkbenchSession(deviceId: device, sessionId: id, title: id, usedAt: at).toJson(),
      ],
    });
    expect((await noteTarget(c, value, [c], projectKey(c, c.projects.first))).$2?.id, 'p');
    expect((await noteTarget(c, value, [c], null)).$2?.id, 'x');
    c.sessions = [session('s')];
    desk.sessions = [
      session('s'),
      session('x', projectId: 'x', more: const {'archived': true}),
    ];
    expect((await noteTarget(c, value, [c], null)).$2?.id, 'x');
    expect(await noteTarget(c, note, [c], null), (c, null));
  });

  test('同名待办、笔记、产物进入队列，普通发送和插话都不开始待办', () async {
    await connect();
    final refs = [
      for (final kind in ['todo', 'note', 'artifact']) SessionMention.resource(kind, 'a', 'A'),
    ];
    final item = Queued(id: 'q', text: '@A @A @A', files: const [], partners: const [], mentions: refs);
    final restored = Queued.fromJson(jsonDecode(jsonEncode(item)), 's');
    for (final turnId in [null, 't']) {
      final command = restored.command('s', turnId, null);
      final json = command.toJson();
      expect(json['references'], isNull);
      expect(json['resourceReferences'], [
        for (final ref in refs) {'pluginId': 'workbench', ...ref.toJson()},
      ]);
      // 只协商了工作台，不能把产物混进去。
      await expectLater(c.client.request<CommandResult>(command), throwsA(isA<RequestFailed>()));
    }
    expect(sent, isEmpty);
    expect(supportsMentions(c.client, [], List.filled(21, start)), isFalse);
  });

  test('插话和排队用本机工作台能力，不依赖产物能力', () async {
    desk.steerReferences = false;
    desk.entities['s'] = [turn('t', ExecutionStatus.running)];
    await connect();
    final chat = await openSession(computers, desk);
    void fill() => chat.draft.setDraft((
      text: '@A @文章',
      partners: [],
      mentions: const [SessionMention.resource('todo', 'a', 'A'), SessionMention.resource('note', 'n', '文章')],
    ));
    fill();
    await chat.send();
    final refs = (sent.single.command as SteerTurn).resourceReferences!;
    expect(refs.map((r) => r.start), [null, null]);
    fill();
    await chat.send(queue: true);
    expect(chat.box.items, hasLength(1));
    desk.emit(ended(2, 't'));
    await until(() => sent.length == 2);
    expect((sent.last.command as SendTurn).resourceReferences!.map((r) => r.toJson()), refs.map((r) => r.toJson()));
  });

  test('建好对话后首句被拒，空文字的待办留在输入框，重启后仍能发送', () async {
    await connect();
    final task = c.resourceTask(start)..attach(start, null);
    await task.load();
    final answer = desk.answer;
    desk.answer = (r) => r.command is SendTurn
        ? Error(
            requestId: r.requestId,
            error: const CommandError(code: 'TurnBusy', message: ''),
          )
        : answer!(r);
    await task.start();
    final chat = c.conversation('s');
    await until(() => chat.failure != null);
    expect(chat.draft.card?.startsTodo, isTrue);
    expect(task.text.card, isNull);
    computers.pause();
    await settle();
    c.client.close();
    desk.answer = answer;
    final again = await Computers.load();
    addTearDown(again.dispose);
    await until(() => again.all.single.live && again.all.single.todosEnabled);
    final restored = await openSession(again, desk);
    expect(restored.draft.card?.startsTodo, isTrue);
    expect(restored.canSend, isTrue);
    await restored.send();
    expect((sent.single.command as SendTurn).resourceReferences!.single.start, isTrue);
    expect(restored.draft.card, isNull);
    expect(desk.commands.whereType<CreateSession>().single.projectId, isNull);
  });

  test('首句断线后基础中继不重投，恢复完整连接才用原 ID 核对', () async {
    await connect();
    final answer = desk.answer!;
    desk.answer = (request) {
      if (request.command is SendTurn && sent.isEmpty) {
        sent.add(request);
        desk.relayTier = RelayTier.ordinary;
        Future.microtask(desk.host.sockets.last.close);
        return const Pong();
      }
      return answer(request);
    };
    final task = c.resourceTask(start)..attach(start, null);
    await task.load();
    await task.start();
    final chat = c.conversation('s');
    await until(() => c.live && c.client.ordinary && chat.interrupted);
    expect(sent, hasLength(1));
    expect(chat.draft.card?.startsTodo, isTrue);
    expect(chat.box.items.single.id, sent.first.requestId);
    desk.relayTier = RelayTier.full;
    await desk.host.sockets.last.close();
    await until(() => sent.length >= 2 && chat.box.items.isEmpty);
    expect(sent.last.toJson(), sent.first.toJson());
    expect(sent, hasLength(2));
    expect(chat.draft.card, isNull);
  });

  test('首句回执丢失后重启，按原 ID 和完整开始命令核对一次', () async {
    await connect();
    final answer = desk.host.onMessage!;
    desk.host.onMessage = (message, reply) {
      if (message is Request && message.command is SendTurn) {
        sent.add(message);
        return;
      }
      answer(message, reply);
    };
    final task = c.resourceTask(start)..attach(start, null);
    await task.load();
    await task.start();
    await until(() => sent.isNotEmpty);
    final first = sent.single;
    expect((first.command as SendTurn).text, '');
    expect((first.command as SendTurn).resourceReferences!.single.toJson(), {
      'pluginId': 'workbench',
      'kind': 'todo',
      'id': 'a',
      'title': 'A',
      'start': true,
    });
    desk.cut();
    await until(() => c.conversation('s').interrupted);
    computers.pause();
    c.client.close();
    desk.host.onMessage = answer;
    final again = await Computers.load();
    addTearDown(again.dispose);
    final chat = again.all.single.conversation('s');
    await until(() => sent.length >= 2 && chat.box.items.isEmpty);
    expect(sent.last.toJson(), first.toJson());
    expect(sent, hasLength(2));
    expect(chat.draft.card, isNull);
    expect(desk.commands.whereType<CreateSession>(), hasLength(1));
  });

  test('只撤销该批，刷新时已经改动和删除的跳过', () async {
    await connect();
    final item = TodosCreatedItem(
      id: 'i',
      status: 'completed',
      todos: [
        for (final id in ['a', 'b', 'missing']) TodoCard(todoId: id, title: id.toUpperCase()),
      ],
    );
    final undo = WorkbenchUndo(c, 's', item);
    expect(undo.commands.keys, ['a', 'b']);
    todos['b'] = todo('b', status: TodoStatus.inProgress, updated: 2);
    await undo.run();
    expect(desk.commands.whereType<DeleteTodo>().single.todoId, 'a');
    expect(c.todos.keys, unorderedEquals(['b', 'c']));
    expect(undo.undone('a'), isTrue);
    expect(undo.commands, isEmpty);
  });

  test('撤销完成恢复原状态，不能覆盖之后的再次完成', () async {
    todos['a'] = todo('a', status: TodoStatus.completed, updated: 3);
    await connect();
    const item = TodoCompletedItem(
      id: 'i',
      status: 'completed',
      todo: TodoCard(todoId: 'a', title: 'A'),
      previousStatus: TodoStatus.inProgress,
    );
    final undo = WorkbenchUndo(c, 's', item, turnEnd: 4);
    await undo.run();
    expect(c.todos['a']!.status, TodoStatus.inProgress);
    expect(undo.commands, isEmpty);
    todos['a'] = todo('a', status: TodoStatus.completed, updated: 9);
    await c.refreshTodos();
    await WorkbenchUndo(c, 's', item, turnEnd: 4).run();
    expect(desk.commands.whereType<UpdateTodo>(), hasLength(1));
  });

  test('撤销保存只删除卡片中的笔记，之后修改过的保留', () async {
    await connect();
    const item = NoteSavedItem(id: 'i', status: 'completed', noteId: 'n', title: '文章', projects: []);
    final undo = WorkbenchUndo(c, 's', item);
    notes['n'] = NoteSummary.fromJson({...note.toJson(), 'updatedAt': 2});
    await undo.run();
    expect(undo.commands, isEmpty);
    expect(desk.commands.whereType<DeleteNote>(), isEmpty);
    notes['n'] = note;
    await c.refreshNotes();
    await undo.run();
    expect(undo.undone('n'), isTrue);
    expect(desk.commands.whereType<DeleteNote>().single.noteId, 'n');
  });
}
