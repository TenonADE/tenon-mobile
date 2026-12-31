import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/notes.dart';
import 'package:tenon_mobile/state/todos.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'artifacts_test.dart' show plugin;
import 'fake_desk.dart';
import 'fake_host.dart';

ArtifactSummary note(String id, [String title = '文章']) => ArtifactSummary(
  id: id,
  title: title,
  kind: ArtifactKind.note,
  entry: 'note.md',
  fileCount: 1,
  latestVersion: 1,
  totalBytes: 0,
  sessions: const [],
  createdAt: 1,
  updatedAt: 2,
);

ArtifactDetail detail(int version) =>
    ArtifactDetail.fromJson({...note('old').toJson(), 'latestVersion': version, 'versions': []});

const url = 'https://example.com/a';

TodoSummary todo(String title, [String? description]) => TodoSummary(
  id: 't',
  title: title,
  description: description,
  status: TodoStatus.pending,
  sessions: const [],
  createdAt: 1,
  updatedAt: 2,
);

Future<FakeDesk> start({Message? Function(Request)? answer}) async {
  final desk = await FakeDesk.start();
  desk.settings = const PeerFeatures(unifiedWorkbench: true, artifactFiles: true);
  desk.answer = (request) {
    if (answer?.call(request) case final result?) return result;
    final result = switch (request.command) {
      ListPlugins() => PluginList(plugins: [plugin('workbench', enabled: true)]),
      ListArtifacts() => ArtifactList(artifacts: [note('old')]),
      ListTodos() => TodoList(todos: [todo(url)]),
      SaveNote cmd => ArtifactPublished(artifact: note(cmd.artifactId)),
      UpdateTodo cmd => TodoResult(todo: todo(cmd.title!)),
      _ => null,
    };
    return result == null ? null : Response(requestId: request.requestId, result: result);
  };
  return desk;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(useRealNetwork);

  test('网址按码点计数，超过 4096 字时自动抓取和手动重试都不发命令', () async {
    final desk = await start(
      answer: (request) => request.command is FetchNote
          ? Response(
              requestId: request.requestId,
              result: const NotePreview(title: '文章', markdown: '正文', method: NoteFetchMethod.local),
            )
          : null,
    );
    final c = (await pairAll([desk])).all.single;
    await until(() => c.workbenchEnabled);
    final fetch = NoteFetch();
    final limit = url + '🍵' * (4096 - url.length);
    expect(noteUrlTooLong(limit), isFalse);
    await fetch.fetch(c, limit);
    expect(fetch.preview?.title, '文章');
    final long = '${limit}a';
    c.saveNoteDraft('new', {'text': long});
    expect(noteUrlTooLong(long), isTrue);
    await fetch.fetch(c, c.noteDraft('new')!['text']);
    await fetch.fetch(c, long, use: NoteFetchMethod.firecrawl);
    expect(fetch.preview, isNull);
    expect(fetch.busy, isFalse);
    expect(desk.commands.whereType<FetchNote>().map((cmd) => cmd.url), [limit]);
  });

  test('换网址、取消之后，旧抓取迟到不能改掉当前预览', () async {
    final ids = <String>[];
    final desk = await start(
      answer: (request) {
        if (request.command is! FetchNote) return null;
        ids.add(request.requestId);
        return const ArtifactUpdated(artifactId: 'unused');
      },
    );
    final c = (await pairAll([desk])).all.single;
    await until(() => c.workbenchEnabled);
    final fetch = NoteFetch();
    final first = fetch.fetch(c, url);
    await until(() => ids.length == 1);
    final second = fetch.fetch(c, '$url/b');
    await until(() => ids.length == 2);
    void finish(int i) => desk.send(
      Response(
        requestId: ids[i],
        result: NotePreview(markdown: '正文$i', title: '抓取$i', method: NoteFetchMethod.local),
      ),
    );
    finish(1);
    await second;
    finish(0);
    await first;
    expect(fetch.preview?.markdown, '正文1');
    final third = fetch.fetch(c, url, use: NoteFetchMethod.firecrawl);
    await until(() => ids.length == 3);
    fetch.cancel();
    finish(2);
    await third;
    await until(() => desk.cancelled.contains(ids.last));
    expect(fetch.preview, isNull);
    expect(fetch.busy, isFalse);
    expect(desk.commands.whereType<SaveNote>(), isEmpty);
  });

  test('分页保留通知的更新、新增和删除，断线后保留摘要', () async {
    late FakeDesk desk;
    desk = await start(
      answer: (request) {
        if (request.command case ListArtifacts(:final cursor)) {
          if (cursor != null) {
            desk.send(ArtifactUpdated(artifactId: 'a', artifact: note('a', '最新')));
            desk.send(const ArtifactUpdated(artifactId: 'b'));
            desk.send(ArtifactUpdated(artifactId: 'c', artifact: note('c')));
          }
          return Response(
            requestId: request.requestId,
            result: ArtifactList(
              artifacts: [note('a'), note('b'), if (cursor != null) note('d')],
              nextCursor: cursor == null ? 'page:2' : null,
            ),
          );
        }
        return null;
      },
    );
    final c = (await pairAll([desk])).all.single;
    await until(() => c.workbenchEnabled && !c.loadingArtifacts);
    expect(desk.commands.whereType<ListArtifacts>().map((cmd) => cmd.cursor), [null, 'page:2']);
    expect(c.artifacts.keys, unorderedEquals(['a', 'c', 'd']));
    expect(c.artifacts['a']!.title, '最新');
    desk.cut();
    await until(() => !c.workbenchEnabled);
    expect(c.artifacts, hasLength(3));
    expect(desk.commands.whereType<GetArtifact>(), isEmpty);
  });

  test('自写和网址离线入同一队列，重启后同一 ID 只发一次，选择与待办独立', () async {
    final folder = await Directory.systemTemp.createTemp('tenon-notes');
    addTearDown(() => folder.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => folder.path,
    );
    final desk = await start();
    final before = await Computers.load();
    final c = await before.pair(desk.host.link());
    await until(() => c.live && c.artifacts.isNotEmpty && c.projects.isNotEmpty);
    await c.cache.flush();
    final reconnect = desk.cut();
    await until(() => !c.workbenchEnabled);
    await before.todoOutbox.recordNote(c, const SaveNote(artifactId: 'link', url: url, markdown: url));
    final cmd = SaveNote(artifactId: 'write', markdown: '标题\n正文', projectId: c.projects.first.id);
    await before.todoOutbox.recordNote(c, cmd);
    c.saveNoteDraft('edit:old', {'version': 1, 'markdown': '还没写完'});
    before.pause();
    expect(desk.commands.whereType<SaveNote>(), isEmpty);
    before.dispose();
    final after = await Computers.load();
    addTearDown(() async {
      after.dispose();
      await desk.host.close();
    });
    expect(after.pendingNotes.last.command.toJson(), cmd.toJson());
    final host = after.todoHosts.single;
    expect(host.artifacts.keys, ['old']);
    expect(host.noteDraft('edit:old'), {'version': 1, 'markdown': '还没写完'});
    expect(after.todoOutbox.initial([host])?.$2, isNull);
    expect(after.todoOutbox.initial([host], note: true)?.$2?.id, c.projects.first.id);
    reconnect();
    await until(() => host.workbenchEnabled);
    after.todoOutbox.send(host);
    await until(() => after.pendingNotes.isEmpty);
    expect(desk.commands.whereType<SaveNote>().map((cmd) => cmd.artifactId), unorderedEquals(['link', 'write']));
    expect((await TodoOutbox.load(after.vault)).notes, isEmpty);
  });

  test('旧待发笔记沿用原 ID、项目和待办关联，仅预览编号跳过，不影响同队列待办', () async {
    final computers = await pairAll([await start()]);
    final vault = computers.vault;
    const base = {'host': 'host', 'name': '电脑', 'createdAt': 1};
    await vault.saveTodoOutbox({
      'items': [
        {
          ...base,
          'command': {'type': 'SaveNote', 'noteId': 'draft', 'draftId': 'preview'},
        },
        {
          ...base,
          'command': {'type': 'CreateTodo', 'todoId': 't', 'title': '待办'},
        },
        {
          ...base,
          'command': {
            'type': 'SaveNote',
            'noteId': 'written',
            'markdown': '正文',
            'title': '标题',
            'projects': [
              {'deviceId': 'd', 'projectId': 'p', 'name': '项目'},
            ],
          },
        },
        {
          ...base,
          'command': {'type': 'SaveNote', 'noteId': 'link', 'url': url},
          'todoId': 't',
          'link': url,
        },
      ],
    });
    final box = await TodoOutbox.load(vault);
    expect(box.items.single.id, 't');
    expect(box.notes.map((n) => n.command.toJson()), [
      const SaveNote(artifactId: 'written', markdown: '正文', title: '标题', projectId: 'p').toJson(),
      const SaveNote(artifactId: 'link', markdown: url, url: url).toJson(),
    ]);
    expect((box.notes.last.todoId, box.notes.last.link), ('t', url));
    await box.discard('written');
    final restored = await TodoOutbox.load(vault);
    expect(restored.notes.single.id, 'link');
    expect(restored.items.single.id, 't');
    expect((await vault.todoOutbox())['items'], hasLength(2));
  });

  test('只移除完整链接，保留同前缀网址、说明和其他属性，空标题取笔记标题', () {
    expect(linkTodo(todo('按 $url 改', '$url/b'), url, note('n'))!.toJson(), {
      'type': 'UpdateTodo',
      'todoId': 't',
      'title': '按 改',
      'artifactId': 'n',
    });
    expect(linkTodo(todo(url, url), url, note('n'))!.toJson(), {
      'type': 'UpdateTodo',
      'todoId': 't',
      'title': '文章',
      'description': null,
      'artifactId': 'n',
    });
    expect(linkTodo(todo('已修改', '$url/b'), url, note('n')), isNull);
  });

  test('待办存成笔记保留原文和项目，重复点击和关联失败重试只产生一份', () async {
    final original = TodoSummary.fromJson({...todo('看资料', '补充说明').toJson(), 'projectId': 'p'});
    final published = <String>{};
    var fail = true;
    final desk = await start(
      answer: (req) {
        final cmd = req.command;
        if (cmd is SaveNote) published.add(cmd.artifactId);
        if (cmd is ListTodos) {
          return Response(
            requestId: req.requestId,
            result: TodoList(todos: [original]),
          );
        }
        if (cmd is! UpdateTodo) return null;
        if (fail) {
          fail = false;
          return Error(
            requestId: req.requestId,
            error: const CommandError(code: 'InternalError', message: 'retry'),
          );
        }
        return Response(
          requestId: req.requestId,
          result: TodoResult(
            previousStatus: original.status,
            todo: TodoSummary.fromJson({
              ...original.toJson(),
              'artifact': {'id': cmd.artifactId!.value, 'title': original.title},
            }),
          ),
        );
      },
    );
    final computers = await pairAll([desk]);
    final c = computers.all.single;
    final box = computers.todoOutbox;
    await until(() => c.todos.isNotEmpty);
    await Future.wait([box.saveTodoAsNote(c, 't'), box.saveTodoAsNote(c, 't')]);
    final first = desk.commands.whereType<SaveNote>().single;
    expect(first.toJson(), {
      'type': 'SaveNote',
      'title': '看资料',
      'markdown': '补充说明',
      'projectId': 'p',
      'artifactId': first.artifactId,
    });
    expect(box.errors[first.artifactId], isNotNull);
    expect(c.todos['t']!.artifact, isNull);
    final restored = await TodoOutbox.load(computers.vault);
    await restored.saveTodoAsNote(c, 't');
    await restored.saveTodoAsNote(c, 't');
    expect(published, {first.artifactId});
    expect(
      desk.commands.whereType<UpdateTodo>().map((cmd) => cmd.toJson()),
      List.filled(2, {'type': 'UpdateTodo', 'todoId': 't', 'artifactId': first.artifactId}),
    );
    expect(restored.notes, isEmpty);
    expect(c.todos['t']!.artifact?.id, first.artifactId);
    expect(c.todos['t']!.description, '补充说明');
  });

  test('无说明时用标题作正文，不覆盖并发关联，离线不创建', () async {
    late FakeDesk desk;
    desk = await start(
      answer: (req) {
        if (req.command is SaveNote) {
          desk.send(
            TodoUpdated(
              todoId: 't',
              todo: TodoSummary.fromJson({
                ...todo(url).toJson(),
                'artifact': {'id': 'other', 'title': '已有产物'},
              }),
            ),
          );
        }
        return null;
      },
    );
    final computers = await pairAll([desk]);
    final c = computers.all.single;
    final box = computers.todoOutbox;
    await until(() => c.todos.isNotEmpty);
    await box.saveTodoAsNote(c, 't');
    expect(desk.commands.whereType<SaveNote>().single.markdown, url);
    expect(desk.commands.whereType<FetchNote>(), isEmpty);
    expect(desk.commands.whereType<UpdateTodo>(), isEmpty);
    expect(c.todos['t']!.artifact?.id, 'other');
    desk.send(TodoUpdated(todoId: 't', todo: todo(url)));
    await until(() => c.todos['t']?.artifact == null);
    desk.cut();
    await until(() => !c.workbenchEnabled);
    await box.saveTodoAsNote(c, 't');
    expect(box.notes, isEmpty);
    expect(desk.commands.whereType<SaveNote>(), hasLength(1));
  });

  test('待办已有未送达的网页摘录时重试原关联，不另建笔记', () async {
    var failed = false;
    final desk = await start(
      answer: (req) {
        if (!failed && req.command is UpdateTodo) {
          failed = true;
          return Error(
            requestId: req.requestId,
            error: const CommandError(code: 'InternalError', message: 'retry'),
          );
        }
        return null;
      },
    );
    final computers = await pairAll([desk]);
    final c = computers.all.single;
    final box = computers.todoOutbox;
    await until(() => c.todos.isNotEmpty);
    await box.recordNote(
      c,
      const SaveNote(artifactId: 'clip', markdown: '文章', url: url),
      todoId: 't',
      link: url,
    );
    await until(() => box.errors.containsKey('clip'));
    await box.saveTodoAsNote(c, 't');
    expect(desk.commands.whereType<SaveNote>().map((cmd) => cmd.artifactId), ['clip', 'clip']);
    expect(box.notes, isEmpty);
  });

  test('保存已成功但待办关联断线，重连沿用笔记 ID 并完成改写', () async {
    var first = true;
    final desk = await start(
      answer: (req) {
        if (req.command is UpdateTodo && first) {
          first = false;
          return const ArtifactUpdated(artifactId: 'unused');
        }
        return null;
      },
    );
    final computers = await pairAll([desk]);
    final c = computers.all.single;
    await until(() => c.todos.isNotEmpty);
    await computers.todoOutbox.recordNote(
      c,
      const SaveNote(artifactId: 'same', url: url, markdown: url),
      todoId: 't',
      link: url,
    );
    await until(() => !first);
    final reconnect = desk.cut();
    await until(() => !c.workbenchEnabled && computers.todoOutbox.sending.isEmpty);
    reconnect();
    await until(() => computers.pendingNotes.isEmpty);
    expect(desk.commands.whereType<SaveNote>().map((cmd) => cmd.artifactId), ['same', 'same']);
    final update = desk.commands.whereType<UpdateTodo>().last;
    expect(update.artifactId?.value, 'same');
    expect(update.title, '文章');
    expect(desk.commands.whereType<DeleteTodo>(), isEmpty);
  });

  test('改回打开时的标题和正文清除草稿，不提交新版本', () async {
    final desk = await start();
    final c = (await pairAll([desk])).all.single;
    final edit = NoteEdit(c, detail(1), 1, '原文');
    expect(edit.changed, isFalse);
    edit.update('新标题', '原文');
    expect(edit.changed, isTrue);
    edit.update('文章', '新正文');
    expect(c.noteDraft('edit:old')!['markdown'], '新正文');
    edit.update('文章', '原文');
    expect(c.noteDraft('edit:old'), isNull);
    expect(edit.changed, isFalse);
    expect(await edit.save((_) async => true), isFalse);
    expect(desk.commands.whereType<UpdateArtifact>(), isEmpty);
  });

  test('恢复旧版草稿提示新版，放弃后重开显示最新正文，保留其他草稿', () async {
    final desk = await start();
    final c = (await pairAll([desk])).all.single;
    await until(() => c.artifacts.isNotEmpty);
    c.saveNoteDraft('new', {'text': '另一篇'});
    NoteEdit(c, detail(1), 1, '原文').update('草稿标题', '草稿正文');
    final edit = NoteEdit(c, detail(2), 2, '新版正文');
    expect(edit.restored, isTrue);
    expect(edit.version, 1);
    expect(edit.newer, isTrue);
    expect((edit.title, edit.markdown), ('草稿标题', '草稿正文'));
    edit.discard();
    expect(c.noteDraft('edit:old'), isNull);
    expect(c.noteDraft('new'), {'text': '另一篇'});
    final next = NoteEdit(c, detail(2), 2, '新版正文');
    expect(next.restored || next.newer || next.changed, isFalse);
    expect((next.version, next.title, next.markdown), (2, '文章', '新版正文'));
    expect(desk.commands.whereType<UpdateArtifact>(), isEmpty);
  });

  test('恢复时和当前内容一致就清掉草稿，编辑期间收到更新仍能识别新版', () async {
    final desk = await start();
    final c = (await pairAll([desk])).all.single;
    await until(() => c.artifacts.isNotEmpty);
    NoteEdit(c, detail(1), 1, '原文').update('文章', '已发布');
    final edit = NoteEdit(c, detail(2), 2, '已发布');
    expect(edit.restored || edit.changed, isFalse);
    expect(c.noteDraft('edit:old'), isNull);
    edit.update('文章', '继续写');
    desk.send(ArtifactUpdated(artifactId: 'old', artifact: ArtifactSummary.fromJson(detail(3).toJson())));
    await until(() => edit.newer);
    expect(edit.markdown, '继续写');
    expect(edit.version, 2);
  });

  test('编辑提交基准版本，冲突保留草稿，确认后用新版本重发', () async {
    final desk = await start(
      answer: (req) {
        if (req.command is GetArtifact) {
          return Response(
            requestId: req.requestId,
            result: ArtifactDetailResult(artifact: detail(2)),
          );
        }
        if (req.command case UpdateArtifact(:final expectedVersion)) {
          if (expectedVersion != 2) {
            return Error(
              requestId: req.requestId,
              error: const CommandError(code: 'ArtifactChanged', message: ''),
            );
          }
          return Response(
            requestId: req.requestId,
            result: ArtifactPublished(
              artifact: ArtifactSummary.fromJson({...note('old').toJson(), 'latestVersion': 3}),
            ),
          );
        }
        return null;
      },
    );
    final computers = await pairAll([desk]);
    final c = computers.all.single;
    await until(() => c.artifacts.isNotEmpty);
    final edit = NoteEdit(c, detail(1), 1, '原文')..update('文章', '我的正文');
    Future<bool> save(bool overwrite) => edit.save((latest) async {
      expect(latest.latestVersion, 2);
      return overwrite;
    });
    expect(await save(false), isFalse);
    expect(edit.newer, isTrue);
    expect(c.noteDraft('edit:old')!['markdown'], '我的正文');
    expect(desk.commands.whereType<UpdateArtifact>().map((cmd) => cmd.expectedVersion), [1]);
    expect(await save(true), isTrue);
    expect(c.noteDraft('edit:old'), isNull);
    expect(desk.commands.whereType<UpdateArtifact>().map((cmd) => cmd.expectedVersion), [1, 1, 2]);
    expect(desk.commands.whereType<UpdateArtifact>().last.markdown, '我的正文');
    expect(c.artifacts['old']!.latestVersion, 3);
  });

  test('阅读时省去与标题相同的首行，正文和原始 Markdown 可区分', () {
    expect(noteContent('# 标题\n\n正文', '标题'), '正文');
    expect(noteContent('标题\n正文', '标题'), '正文');
    expect(noteContent('## 小标题\n正文', '标题'), '## 小标题\n正文');
    expect(noteContent('单行', '单行'), '单行');
  });
}
