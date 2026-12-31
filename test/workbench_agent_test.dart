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

import 'artifacts_test.dart' show artifact, plugin;
import 'fake_desk.dart';
import 'fake_host.dart';
import 'items.dart';

const start = SessionMention.resource('todo', 'a', 'A', pinned: true);
const article = SessionMention.resource('artifact', 'n', '文章', pinned: true);

TodoSummary todo(String id, {TodoStatus status = TodoStatus.pending, int updated = 1}) => TodoSummary(
  id: id,
  title: id.toUpperCase(),
  status: status,
  sessions: const [],
  createdAt: 1,
  updatedAt: updated,
  completedAt: status == TodoStatus.completed ? updated : null,
);

const note = ArtifactSummary(
  id: 'n',
  title: '文章',
  kind: ArtifactKind.note,
  entry: 'note.md',
  fileCount: 1,
  latestVersion: 1,
  totalBytes: 1,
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
  final sent = <Request>[];

  setUp(() async {
    useRealNetwork();
    sent.clear();
    todos = {
      for (final id in ['a', 'b', 'c']) id: todo(id),
    };
    desk = await FakeDesk.start();
    desk
      ..settings = const PeerFeatures(unifiedWorkbench: true)
      ..runtimes = [runtime('r', steer: true)]
      ..sessions = [session('s')]
      ..answer = (request) {
        final command = request.command;
        if (command is SendTurn || command is SteerTurn) sent.add(request);
        if (command is DeleteTodo) todos.remove(command.todoId);
        final result = switch (command) {
          ListPlugins() => PluginList(plugins: [plugin('workbench', enabled: true)]),
          ListTodos() => TodoList(todos: todos.values.toList()),
          ListArtifacts() => const ArtifactList(artifacts: [note]),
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

  Future<void> connect() async {
    computers = await pairAll([desk]);
    c = computers.all.first;
    await until(() => c.workbenchEnabled && !c.loadingTodos && !c.loadingArtifacts);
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
    task.text.unpin();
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
      'kind': 'artifact',
      'id': 'n',
      'title': '文章',
      'card': true,
    });
    expect(c.newTask.text.text, '别的事');
  });

  test('做成页面预填可编辑的普通引用，和开始做草稿分开，发送也不启动待办', () async {
    await connect();
    final ref = c.resource('todo', 'a', 'A');
    final original = c.resourceTask(start)..attach(start, null);
    original.text.text = '继续做';
    final task = c.resourceTask(ref, conversion: 'html')..attach(ref, 'p', prompt: '做成页面');
    await task.load();
    expect(task.text.card, isNull);
    expect(task.text.text, '@A 做成页面');
    expect(task.text.mentions.single.start, 0);
    expect(task.projectId, 'p');
    expect(desk.commands.whereType<CreateSession>(), isEmpty);
    expect(sent, isEmpty);
    task.text.text = '@A 做成新页面';
    await task.start();
    await until(() => sent.isNotEmpty);
    final cmd = sent.single.command as SendTurn;
    expect(cmd.text, '@A 做成新页面');
    expect(cmd.resourceReferences!.single.toJson(), {'pluginId': 'workbench', 'kind': 'todo', 'id': 'a', 'title': 'A'});
    expect(original.text.text, '继续做');
    expect(original.text.card, start);
    expect(desk.commands.whereType<UpdateTodo>(), isEmpty);
    expect(c.todos['a']!.status, TodoStatus.pending);
  });

  test('做成页面删去引用后重开保留编辑过的草稿', () async {
    await connect();
    final ref = c.resource('todo', 'a', 'A');
    final task = c.resourceTask(ref, conversion: 'html')..attach(ref, null, prompt: '做成页面');
    task.text.text = '我的要求';
    task.attach(ref, null, prompt: '做成页面');
    expect(task.text.text, '我的要求');
    expect(task.text.mentions, isEmpty);
    expect(task.scratch, isTrue);
  });

  test('产物转换各自保留草稿，引用不改变项目和待办状态', () async {
    await connect();
    for (final target in ['todo', 'html', 'note']) {
      final task = c.resourceTask(article, conversion: target)..attach(article, 'p', prompt: target);
      expect(task.text.card, article);
      expect(task.text.text, target);
      expect(task.text.card!.startsTodo, isFalse);
    }
    expect(c.resourceTask(article).written, isFalse);
    expect(sent, isEmpty);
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
    desk.send(const ArtifactUpdated(artifactId: 'n'));
    await until(() => !c.artifacts.containsKey('n'));
    expect(task.ready, isFalse);
    task.attach(const SessionMention.resource('todo', 'b', 'B', pinned: true), null);
    expect(task.ready, isTrue);
    desk.send(PluginUpdated(pluginId: 'workbench', plugin: plugin('workbench')));
    await until(() => !c.workbenchEnabled);
    expect(task.ready, isFalse);
    expect(task.text.card?.id, 'b');
    expect(await task.start(), isNull);
  });

  late FakeDesk other;
  late Computer b;
  const source = ResourceSource(deviceId: 'host', name: '书房的 Mac');
  Future<void> pair({bool workbench = false, bool access = true, bool running = false}) async {
    desk.settings = const PeerFeatures(unifiedWorkbench: true, resourceAccess: true, remoteProjects: true);
    final answer = desk.answer!;
    desk.answer = (r) {
      final result = switch (r.command) {
        GetTodo(:final todoId) => TodoResult(todo: todos[todoId]!),
        ListArtifacts() => ArtifactList(artifacts: [note, artifact(2)]),
        _ => null,
      };
      return result == null ? answer(r) : Response(requestId: r.requestId, result: result);
    };
    other = await FakeDesk.start(name: '客厅');
    other.host.deviceId = 'B';
    other
      ..settings = PeerFeatures(resourceAccess: access, unifiedWorkbench: true, remoteProjects: true)
      ..runtimes = [runtime('r', steer: true)]
      ..sessions = [session('s')]
      ..answer = (r) {
        if (r.command is SendTurn || r.command is SteerTurn) sent.add(r);
        final result = switch (r.command) {
          ListPlugins() => PluginList(plugins: [plugin('workbench', enabled: workbench)]),
          ListTodos() => TodoList(todos: [todo('a')]),
          ListArtifacts() => const ArtifactList(artifacts: []),
          CreateSession() => session('s'),
          SendTurn() => turn('next', ExecutionStatus.running),
          _ => null,
        };
        return result == null ? null : Response(requestId: r.requestId, result: result);
      };
    if (running) other.entities['s'] = [turn('t', ExecutionStatus.running)];
    computers = await pairAll([desk, other]);
    c = computers.all.first;
    b = computers.all.last;
    await until(
      () =>
          c.workbenchEnabled &&
          !c.loadingTodos &&
          !c.loadingArtifacts &&
          (!workbench || b.workbenchEnabled && !b.loadingTodos),
    );
  }

  test('跨电脑空发全局待办，手机断开来源电脑、对话电脑没开工作台，重连原样重投', () async {
    await pair();
    final card = c.resource('todo', 'a', 'A', pinned: true);
    final task = c.resourceTask(card)..attach(card, null);
    final target = b.resourceTask(card);
    task.moveDraftTo(target);
    target.pickProject('p');
    desk.cut();
    await until(() => !c.usable);
    await target.load();
    expect(target.ready, isTrue);
    expect(target.text.card, card);
    expect(task.text.card, isNull);
    final reply = other.host.onMessage!;
    other.host.onMessage = (message, send) {
      if (message is Request && message.command is SendTurn) {
        sent.add(message);
        return;
      }
      reply(message, send);
    };
    await target.start();
    await until(() => sent.isNotEmpty);
    final first = sent.single;
    expect(other.commands.whereType<CreateSession>().single.projectId, 'p');
    final ref = (first.command as SendTurn).resourceReferences!.single;
    expect(ref.start, isTrue);
    expect(ref.source!.toJson(), source.toJson());
    expect(desk.commands.whereType<UpdateTodo>(), isEmpty);
    expect(desk.commands.whereType<ImportTodo>(), isEmpty);
    final chat = b.conversation('s');
    final saved = Queued.fromJson(jsonDecode(jsonEncode(chat.box.items.single)), 's');
    expect(saved.sent!.toJson(), first.command.toJson());
    other.host.onMessage = reply;
    await other.host.sockets.last.close();
    await until(() => sent.length == 2 && chat.box.items.isEmpty);
    expect(sent.last.toJson(), first.toJson());
  });

  test('同 ID 引用按电脑分开，排队后笔记、产物和跨电脑待办带来源，本机待办省略来源', () async {
    await pair(workbench: true, running: true);
    final chat = b.conversation('s')..open(opened: b.sessions!.single);
    await until(() => chat.live && other.credited.contains('s'));
    final refs = [
      c.resource('todo', 'a', 'A'),
      b.resource('todo', 'a', 'A'),
      c.resource('artifact', 'n', '文章'),
      c.resource('artifact', 'a', '首页'),
    ];
    expect(refs[0].same(refs[1]), isFalse);
    chat.draft.setDraft((text: '@A @A @文章 @首页', partners: [], mentions: refs));
    await chat.send(queue: true);
    expect(chat.box.items, hasLength(1));
    final restored = Queued.fromJson(jsonDecode(jsonEncode(chat.box.items.single)), 's');
    expect(restored.mentions.map((m) => m.deviceId), ['host', 'B', 'host', 'host']);
    other.emit(ended(2, 't'));
    await until(() => sent.isNotEmpty);
    final result = (sent.single.command as SendTurn).resourceReferences!;
    expect(result.map((r) => r.source?.deviceId), ['host', null, 'host', 'host']);
    expect(result.every((r) => r.start == null), isTrue);
  });

  test('跨电脑引用被拒后原地暂停，保留队列和下一条草稿', () async {
    await pair(running: true);
    final chat = b.conversation('s')..open(opened: b.sessions!.single);
    await until(() => chat.live && other.credited.contains('s'));
    final receive = other.answer!;
    other.answer = (r) {
      if (r.command is! SendTurn) return receive(r);
      sent.add(r);
      return Error(
        requestId: r.requestId,
        error: const CommandError(code: 'TargetOffline', message: ''),
      );
    };
    final ref = c.resource('artifact', 'n', '文章');
    chat.draft.setDraft((text: '@文章', partners: [], mentions: [ref]));
    await chat.send(queue: true);
    chat.draft.text = '下一条';
    other.emit(ended(2, 't'));
    await until(() => chat.failure?.resource?.code == 'TargetOffline');
    expect(chat.box.paused, isTrue);
    expect(chat.box.items.single.mentions.single.same(ref), isTrue);
    expect(chat.draft.text, '下一条');
    expect(chat.box.items.single.sent, isNull);
    other.answer = receive;
    chat.pump(resume: true);
    await until(() => chat.box.items.isEmpty);
    expect(sent.last.toJson(), sent.first.toJson());
  });

  test('跨电脑插话和笔记项目都跟随实际电脑，普通会话草稿仍留在原处', () async {
    await pair(running: true);
    expect(artifactTarget(c, null, computers.shown, projectKey(b, b.projects.first)).$2, isNotNull);
    final ref = c.resource('artifact', 'n', '文章');
    c.newTask.text.setDraft((text: '@文章', partners: [], mentions: [ref]));
    c.newTask.moveDraftTo(b.newTask);
    expect(b.newTask.text.mentions.single.deviceId, c.host.deviceId);
    b.newTask.text.setDraft((text: '@对话', partners: [], mentions: const [SessionMention('s', '对话')]));
    b.newTask.moveDraftTo(c.newTask);
    expect(c.newTask.text.text, isEmpty);
    expect(b.newTask.text.text, '@对话');
    final chat = b.conversation('s')..open(opened: b.sessions!.single);
    await until(() => chat.live && other.credited.contains('s'));
    chat.draft.setDraft((text: '@文章', partners: [], mentions: [ref]));
    await chat.send();
    expect((sent.single.command as SteerTurn).resourceReferences!.single.source!.toJson(), source.toJson());
    desk.send(const ArtifactUpdated(artifactId: 'n'));
    await until(() => !c.artifacts.containsKey('n'));
    expect(c.resourceIssue([ref])!.code, 'NotFound');
  });

  test('手机断开来源电脑后直接带来源发送，对话电脑拒收时保留原文和引用', () async {
    await pair();
    final chat = b.conversation('s')..open(opened: b.sessions!.single);
    await until(() => chat.live && other.credited.contains('s'));
    final ref = c.resource('artifact', 'n', '文章');
    chat.draft.setDraft((text: '@文章', partners: [], mentions: [ref]));
    desk.cut();
    await until(() => !c.usable);
    final receive = other.answer!;
    other.answer = (r) {
      if (r.command is! SendTurn) return receive(r);
      sent.add(r);
      return Error(
        requestId: r.requestId,
        error: const CommandError(code: 'PeerNotLinked', message: ''),
      );
    };
    await chat.send();
    expect((sent.single.command as SendTurn).resourceReferences!.single.source!.toJson(), source.toJson());
    expect(chat.failure!.resource!.code, 'PeerNotLinked');
    expect(chat.draft.mentions.single.same(ref), isTrue);
    expect(chat.draft.text, '@文章');
    expect(chat.box.items, isEmpty);
  });

  test('@ 会话候选包含仅由对方连过来的电脑，来源电脑支持时可选无项目会话', () async {
    await pair();
    final receive = other.answer!;
    final inbound = RemoteComputer(
      peerId: desk.host.peerId,
      name: c.host.name,
      state: RemoteComputerState.online,
      projects: const [],
    );
    other.answer = (r) => r.command is ListRemoteProjects
        ? Response(
            requestId: r.requestId,
            result: RemoteProjects(computers: [if ((r.command as ListRemoteProjects).linked == true) inbound]),
          )
        : receive(r);
    expect(await b.mentionPeers(), {c: desk.host.peerId});
    expect(c.canMentionRemotely(session('temp', projectId: 'tmp')), isTrue);
    expect(c.canMentionRemotely(session('removed', projectId: 'gone')), isFalse);
  });

  test('旧电脑不发送跨机命令，不能按同名本机待办处理', () async {
    await pair(workbench: true, access: false);
    final card = c.resource('todo', 'a', 'A', pinned: true);
    expect(b.resourceIssue([card])!.code, 'PeerUnsupported');
    final receive = other.answer!;
    other.answer = (r) => r.command is ListRemoteProjects
        ? Response(
            requestId: r.requestId,
            result: const RemoteProjects(computers: []),
          )
        : receive(r);
    await b.mentionPeers();
    expect(other.commands.whereType<ListRemoteProjects>().single.linked, isNull);
    expect(b.canMentionRemotely(session('temp', projectId: 'tmp')), isFalse);
    expect(b.canMentionRemotely(session('regular')), isTrue);
    await expectLater(b.client.request<CommandResult>(const GetTodo(todoId: 'a')), throwsA(isA<RequestFailed>()));
    expect(other.commands.whereType<GetTodo>(), isEmpty);
  });

  test('完成卡撤销发到条目所在电脑，另一台同 ID 待办不受影响', () async {
    todos['a'] = todo('a', status: TodoStatus.completed, updated: 3);
    await pair(workbench: true);
    const item = TodoCompletedItem(
      id: 'i',
      status: 'completed',
      todo: TodoCard(deviceId: 'host', todoId: 'a', title: 'A'),
      previousStatus: TodoStatus.inProgress,
    );
    final undo = WorkbenchUndo(b, 's', item, turnEnd: 4);
    expect(undo.owner, c);
    await undo.run();
    expect(c.todos['a']!.status, TodoStatus.inProgress);
    expect(b.todos['a']!.status, TodoStatus.pending);
    expect(other.commands.whereType<UpdateTodo>(), isEmpty);
  });

  test('跨机改项目保留历史和原电脑笔记，删除失败后可继续', () async {
    todos['b'] = TodoSummary.fromJson({
      ...todo('b').toJson(),
      'artifact': const TodoArtifact(id: 'n', title: '文章').toJson(),
      'sessions': [const WorkbenchSession(deviceId: 'B', sessionId: 's', title: '会话', usedAt: 1).toJson()],
    });
    await pair(workbench: true);
    final answer = desk.answer!;
    desk.answer = (r) => r.command is DeleteTodo
        ? Error(
            requestId: r.requestId,
            error: const CommandError(code: 'InternalError', message: ''),
          )
        : answer(r);
    final receive = other.answer!;
    TodoSummary? imported;
    other.answer = (r) => r.command is ImportTodo
        ? Response(
            requestId: r.requestId,
            result: TodoResult(todo: imported ??= (r.command as ImportTodo).todo),
          )
        : receive(r);
    const change = UpdateTodo(todoId: 'b', projectId: Nullable('p'));
    await expectLater(moveTodo(c, b, change), throwsA(isA<ResourceIssue>().having((e) => e.code, 'issue', 'partial')));
    expect(c.todos.containsKey('b'), isTrue);
    expect(imported!.projectId, 'p');
    expect(imported!.artifact!.deviceId, c.host.deviceId);
    expect(b.device(imported!.artifact!.deviceId), c);
    expect(imported!.sessions.single.deviceId, 'B');
    desk.answer = answer;
    await moveTodo(c, b, change);
    expect(c.todos.containsKey('b'), isFalse);
    expect(b.todos['b']!.toJson(), imported!.toJson());
    expect(other.commands.whereType<ImportTodo>(), hasLength(2));
  });

  test('待办搬回笔记所在电脑，导入返回最新笔记标题时仍删除原件', () async {
    todos['b'] = TodoSummary.fromJson({
      ...todo('b').toJson(),
      'artifact': const TodoArtifact(id: 'n', deviceId: 'B', title: '旧标题').toJson(),
    });
    await pair(workbench: true);
    final receive = other.answer!;
    other.answer = (r) {
      if (r.command case ImportTodo(:final todo)) {
        final imported = TodoSummary.fromJson({
          ...todo.toJson(),
          'artifact': {...todo.artifact!.toJson(), 'title': '新标题'},
        });
        return Response(
          requestId: r.requestId,
          result: TodoResult(todo: imported),
        );
      }
      return receive(r);
    };
    await moveTodo(c, b, const UpdateTodo(todoId: 'b', projectId: Nullable('p')));
    expect(desk.commands.whereType<DeleteTodo>().single.todoId, 'b');
    expect(b.todos['b']!.artifact!.title, '新标题');
  });

  test('目标已有不同内容，保留原待办', () async {
    await pair(workbench: true);
    final receive = other.answer!;
    other.answer = (r) => r.command is ImportTodo
        ? Response(
            requestId: r.requestId,
            result: TodoResult(todo: todo('a')),
          )
        : receive(r);
    await expectLater(
      moveTodo(c, b, const UpdateTodo(todoId: 'a', projectId: Nullable('p'))),
      throwsA(isA<ResourceIssue>()),
    );
    expect(desk.commands.whereType<DeleteTodo>(), isEmpty);
    other.cut();
    await until(() => !b.usable);
    expect(moveIssue(c, b)!.code, 'offline');
  });

  test('产物优先当前筛选，其次所属项目，无匹配就无项目', () async {
    await connect();
    final project = Project(id: 'x', deviceId: c.host.deviceId, name: 'X', path: '/x');
    c.projects = [...c.projects, project];
    expect(artifactTarget(c, 'x', [c], projectKey(c, c.projects.first)).$2?.id, 'p');
    expect(artifactTarget(c, 'x', [c], null).$2?.id, 'x');
    expect(artifactTarget(c, null, [c], null), (c, null));
  });

  test('同名待办和产物进入队列，普通发送和插话都不开始待办', () async {
    await connect();
    final refs = [
      for (final kind in ['todo', 'artifact']) SessionMention.resource(kind, 'a', 'A'),
    ];
    final item = Queued(id: 'q', text: '@A @A', files: const [], partners: const [], mentions: refs);
    final restored = Queued.fromJson(jsonDecode(jsonEncode(item)), 's');
    for (final turnId in [null, 't']) {
      final command = restored.command('s', turnId, null);
      final json = command.toJson();
      expect(json['references'], isNull);
      expect(json['resourceReferences'], [
        for (final ref in refs) {'pluginId': 'workbench', ...ref.toJson()},
      ]);
      expect(supportsMentions(c.client, [], refs), isTrue);
    }
    expect(sent, isEmpty);
    expect(supportsMentions(c.client, [], List.filled(21, start)), isFalse);
  });

  test('插话和排队共用工作台能力', () async {
    desk.steerReferences = false;
    desk.entities['s'] = [turn('t', ExecutionStatus.running)];
    await connect();
    final chat = await openSession(computers, desk);
    void fill() => chat.draft.setDraft((
      text: '@A @文章',
      partners: [],
      mentions: const [SessionMention.resource('todo', 'a', 'A'), SessionMention.resource('artifact', 'n', '文章')],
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
    await until(() => again.all.single.live && again.all.single.workbenchEnabled);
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
      'card': true,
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
}
