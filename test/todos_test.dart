import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/todos.dart';
import 'package:tenon_mobile/state/vault.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'artifacts_test.dart' show plugin;
import 'fake_desk.dart';
import 'fake_host.dart';

TodoSummary todo(String id, {String? title, TodoQuadrant? quadrant, TodoStatus status = TodoStatus.pending}) =>
    TodoSummary(
      id: id,
      title: title ?? id,
      quadrant: quadrant,
      status: status,
      createdAt: 10,
      updatedAt: 20,
      completedAt: status == TodoStatus.completed ? 20 : null,
      sessions: const [],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(useRealNetwork);

  Future<FakeDesk> start({CommandResult Function(ListTodos)? list}) async {
    final desk = await FakeDesk.start();
    desk.settings = const PeerFeatures(unifiedWorkbench: true);
    desk.answer = (request) {
      final result = switch (request.command) {
        ListPlugins() => PluginList(plugins: [plugin('workbench', enabled: true)]),
        ListArtifacts() => const ArtifactList(artifacts: []),
        ListTodos cmd => list?.call(cmd) ?? const TodoList(todos: []),
        CreateTodo cmd => TodoResult(
          todo: todo(cmd.todoId, title: cmd.title, quadrant: cmd.quadrant),
        ),
        UpdateTodo cmd => TodoResult(
          todo: todo(cmd.todoId, quadrant: cmd.quadrant?.value, status: cmd.status ?? TodoStatus.pending),
        ),
        DeleteTodo() => const Ok(),
        _ => null,
      };
      return result == null ? null : Response(requestId: request.requestId, result: result);
    };
    return desk;
  }

  test('长行按码点切分，换行后的说明保留，整段只记一条', () {
    final first = '🍵' * 200;
    expect(todoText('$first后续\n下一行'), (title: first, description: '后续\n下一行'));
    expect(todoText('标题\n$first\n说明'), (title: '标题', description: '$first\n说明'));
    expect(todoText('只有标题'), (title: '只有标题', description: null));
  });

  test('翻页时通知新增、更新和删除优先，重拉清掉旧列表', () async {
    late FakeDesk desk;
    desk = await start(
      list: (cmd) {
        if (cmd.cursor == null) return TodoList(todos: [todo('a'), todo('b')], nextCursor: 'next/2');
        desk.send(
          TodoUpdated(
            todoId: 'a',
            todo: todo('a', status: TodoStatus.inProgress),
          ),
        );
        desk.send(const TodoUpdated(todoId: 'b'));
        desk.send(TodoUpdated(todoId: 'c', todo: todo('c')));
        return TodoList(todos: [todo('a'), todo('b'), todo('d')]);
      },
    );
    final c = (await pairAll([desk])).all.single;
    await until(() => c.workbenchEnabled && !c.loadingTodos);
    expect(desk.commands.whereType<ListTodos>().map((cmd) => cmd.cursor), [null, 'next/2']);
    expect(c.todos.keys, unorderedEquals(['a', 'c', 'd']));
    expect(c.todos['a']!.status, TodoStatus.inProgress);
    expect(desk.commands.whereType<ListArtifacts>(), hasLength(1));
    desk.send(TodoUpdated(todoId: 'old', todo: todo('old')));
    await until(() => c.todos.containsKey('old'));
    await c.refreshTodos();
    expect(c.todos.containsKey('old'), isFalse);
    desk.send(PluginUpdated(pluginId: 'workbench', plugin: plugin('workbench')));
    await until(() => !c.workbenchEnabled);
    expect(c.todos, isEmpty);
  });

  test('象限和完成状态可修改、清空和撤销，删除后不再列出', () async {
    final desk = await start();
    final c = (await pairAll([desk])).all.single;
    await until(() => c.workbenchEnabled);
    for (final q in TodoQuadrant.values) {
      await c.writeTodo(UpdateTodo(todoId: 't', quadrant: Nullable(q), status: TodoStatus.completed));
      expect(c.todos['t']!.quadrant, q);
      expect(c.todos['t']!.completedAt, 20);
    }
    await c.writeTodo(const UpdateTodo(todoId: 't', quadrant: Nullable(null), status: TodoStatus.pending));
    expect(desk.commands.whereType<UpdateTodo>().last.toJson(), {
      'type': 'UpdateTodo',
      'todoId': 't',
      'quadrant': null,
      'status': 'pending',
    });
    expect(c.todos['t']!.quadrant, isNull);
    expect(c.todos['t']!.completedAt, isNull);
    await c.writeTodo(const DeleteTodo(todoId: 't'));
    expect(c.todos, isEmpty);
  });

  test('基础中继不发待办命令，即使对方声明支持', () async {
    final desk = await start()
      ..relayTier = RelayTier.ordinary;
    final c = (await pairAll([desk])).all.single;
    expect(c.workbenchEnabled, isFalse);
    await expectLater(c.client.request<TodoList>(const ListTodos()), throwsA(isA<RequestFailed>()));
    expect(desk.commands.whereType<ListTodos>(), isEmpty);
  });

  test('断线后列表只读，重启仍有待发，恢复时同一 ID 只发一次', () async {
    final folder = await Directory.systemTemp.createTemp('tenon-todos');
    addTearDown(() => folder.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => folder.path,
    );
    final desk = await start(list: (_) => TodoList(todos: [todo('existing')]));
    final before = await Computers.load();
    final c = await before.pair(desk.host.link());
    await until(() => c.live && c.todos.isNotEmpty);
    await c.cache.flush();
    final reconnect = desk.cut();
    await until(() => !c.workbenchEnabled);
    expect(c.canRecordTodo, isTrue);
    expect(c.todos.keys, ['existing']);
    await expectLater(c.writeTodo(const DeleteTodo(todoId: 'existing')), throwsA(isA<Disconnected>()));
    const cmd = CreateTodo(todoId: 'same', title: '离线', projectId: 'p', quadrant: TodoQuadrant.importantUrgent);
    await before.todoOutbox.record(c, cmd);
    expect(desk.commands.whereType<CreateTodo>(), isEmpty);
    before.dispose();
    final after = await Computers.load();
    addTearDown(() async {
      after.dispose();
      await desk.host.close();
    });
    expect(after.pendingTodos.single.command.toJson(), cmd.toJson());
    expect(after.showWorkbench, isTrue);
    expect(after.todoHosts.single.todos.keys, ['existing']);
    expect(after.todoHosts.single.workbenchEnabled, isFalse);
    expect(after.todoOutbox.initial(after.todoHosts)?.$2?.id, 'p');
    reconnect();
    final host = after.all.single;
    await until(() => host.workbenchEnabled);
    after.todoOutbox.send(host);
    await until(() => after.pendingTodos.isEmpty);
    expect(desk.commands.whereType<CreateTodo>().single.toJson(), cmd.toJson());
    expect(host.todos['same']!.quadrant, cmd.quadrant);
    expect((await TodoOutbox.load(after.vault)).items, isEmpty);
  });

  test('回执丢失后按原 ID 重试，保留电脑上已经改过的内容', () async {
    final desk = await start();
    final computers = await pairAll([desk]);
    final c = computers.all.single;
    await until(() => c.workbenchEnabled);
    final original = desk.answer!;
    var first = true;
    desk.answer = (req) {
      if (req.command is! CreateTodo) return original(req);
      if (first) {
        first = false;
        return TodoUpdated(todoId: 'id', todo: todo('id'));
      }
      return Response(
        requestId: req.requestId,
        result: TodoResult(todo: todo('id', title: '电脑已修改')),
      );
    };
    await computers.todoOutbox.record(c, const CreateTodo(todoId: 'id', title: '手机'));
    await until(() => c.todos.containsKey('id'));
    final reconnect = desk.cut();
    await until(() => !c.workbenchEnabled && computers.todoOutbox.sending.isEmpty);
    reconnect();
    await until(() => computers.pendingTodos.isEmpty && !c.loadingTodos);
    expect(c.todos.values.single.title, '电脑已修改');
    expect(desk.commands.whereType<CreateTodo>().map((cmd) => cmd.todoId), ['id', 'id']);
  });

  test('合并仓库按相对目录区分，记录后记住电脑和项目，全局清空项目但保留仓库选择', () async {
    final a = await start();
    final b = await start();
    Project project(String id, String root, [String sub = '']) => Project(
      id: id,
      deviceId: id,
      name: 'same',
      path: '$root$sub',
      repository: ProjectRepository(id: root, repositoryKey: 'same-repo', root: root, worktree: false),
    );
    a.projects = [project('p', '/a'), project('sub', '/a', '/lib')];
    b.projects = [project('other', '/b')];
    final computers = await pairAll([a, b]);
    await until(() => computers.todoHosts.length == 2);
    final hosts = computers.todoHosts;
    final c = hosts.last;
    final box = computers.todoOutbox;
    expect(box.initial(hosts), (hosts.first, null));
    expect(box.projects(hosts), hasLength(2));
    // 带着待办换电脑只认同一个仓库里的同一个目录，没有就是无项目。
    expect(sameProject(hosts.first, 'p', c), 'other');
    expect(sameProject(hosts.first, 'sub', c), isNull);
    expect(sameProject(hosts.first, null, c), isNull);
    expect(box.initial(hosts), (hosts.first, null));
    await box.record(c, const CreateTodo(todoId: '1', title: '项目', projectId: 'other'));
    await until(() => box.items.isEmpty);
    expect((await TodoOutbox.load(computers.vault)).initial(hosts), (c, c.projects.first));
    await box.record(c, const CreateTodo(todoId: '2', title: '全局'));
    await until(() => box.items.isEmpty);
    final saved = await TodoOutbox.load(computers.vault);
    expect(saved.initial(hosts), (c, null));
    expect(saved.projects(hosts).values.first, (c, c.projects.first));
    computers.view.computer = hosts.first.host.id;
    expect(computers.todoHosts, [hosts.first]);
  });

  test('移除目标电脑后仍能看到待发，改投另一台或删除', () async {
    final a = await start();
    final b = await start();
    final computers = await pairAll([a, b]);
    await until(() => computers.todoHosts.length == 2);
    final c = computers.all.first;
    a.cut();
    await until(() => !c.workbenchEnabled);
    final box = computers.todoOutbox;
    const cmd = CreateTodo(todoId: 'keep', title: '保留');
    await box.record(c, cmd);
    await box.record(c, const CreateTodo(todoId: 'drop', title: '删除'));
    await computers.remove(c);
    computers.view.computer = computers.all.single.host.id;
    expect(computers.pendingTodos, hasLength(2));
    await box.discard('drop');
    await box.record(computers.all.single, cmd);
    await until(() => box.items.isEmpty);
    expect(b.commands.whereType<CreateTodo>().single.todoId, 'keep');
  });

  test('网页版未同意保存时待发和选择只进内存', () async {
    final private = await Vault.open(askFirst: true);
    final desk = await start();
    final c = (await pairAll([desk])).all.single;
    desk.cut();
    await until(() => !c.workbenchEnabled);
    final box = await TodoOutbox.load(private);
    await box.record(c, const CreateTodo(todoId: 'local', title: '本页'));
    expect((await TodoOutbox.load(private)).items.single.command.title, '本页');
    expect((await Vault().todoOutbox()), isEmpty);
  });
}
