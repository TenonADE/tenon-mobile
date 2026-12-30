import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/artifact_files.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/notes.dart';
import 'package:tenon_mobile/state/todos.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'artifacts_test.dart' show plugin;
import 'fake_desk.dart';
import 'fake_host.dart';

NoteSummary note(String id, [String title = '文章']) => NoteSummary(
  id: id,
  title: title,
  kind: NoteKind.markdown,
  imageCount: 0,
  totalBytes: 0,
  projects: const [],
  sessions: const [],
  createdAt: 1,
  updatedAt: 2,
);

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
  desk.settings = const PeerFeatures(workbench: true, artifactFiles: true);
  desk.answer = (request) {
    if (answer?.call(request) case final result?) return result;
    final result = switch (request.command) {
      ListPlugins() => PluginList(plugins: [plugin('workbench', enabled: true)]),
      ListNotes() => NoteList(notes: [note('old')]),
      ListTodos() => TodoList(todos: [todo(url)]),
      SaveNote cmd => NoteResult(note: note(cmd.noteId)),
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

  test('换网址、取消之后，旧抓取迟到不能改掉当前预览', () async {
    final ids = <String>[];
    final desk = await start(
      answer: (request) {
        if (request.command is! FetchNote) return null;
        ids.add(request.requestId);
        return const NoteUpdated(noteId: 'unused');
      },
    );
    final c = (await pairAll([desk])).all.single;
    await until(() => c.todosEnabled);
    final fetch = NoteFetch();
    final first = fetch.fetch(c, url);
    await until(() => ids.length == 1);
    final second = fetch.fetch(c, '$url/b');
    await until(() => ids.length == 2);
    void finish(int i) => desk.send(
      Response(
        requestId: ids[i],
        result: NotePreview(draftId: 'draft$i', title: '抓取$i', imageCount: 0, method: NoteFetchMethod.local),
      ),
    );
    finish(1);
    await second;
    finish(0);
    await first;
    expect(fetch.preview?.draftId, 'draft1');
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
        if (request.command case ListNotes(:final cursor)) {
          if (cursor != null) {
            desk.send(NoteUpdated(noteId: 'a', note: note('a', '最新')));
            desk.send(const NoteUpdated(noteId: 'b'));
            desk.send(NoteUpdated(noteId: 'c', note: note('c')));
          }
          return Response(
            requestId: request.requestId,
            result: NoteList(
              notes: [note('a'), note('b'), if (cursor != null) note('d')],
              nextCursor: cursor == null ? 'page:2' : null,
            ),
          );
        }
        return null;
      },
    );
    final c = (await pairAll([desk])).all.single;
    await until(() => c.todosEnabled && !c.loadingNotes);
    expect(desk.commands.whereType<ListNotes>().map((cmd) => cmd.cursor), [null, 'page:2']);
    expect(c.notes.keys, unorderedEquals(['a', 'c', 'd']));
    expect(c.notes['a']!.title, '最新');
    desk.cut();
    await until(() => !c.todosEnabled);
    expect(c.notes, hasLength(3));
    expect(desk.commands.whereType<GetNote>(), isEmpty);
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
    await until(() => c.live && c.notes.isNotEmpty && c.projects.isNotEmpty);
    await c.cache.flush();
    final reconnect = desk.cut();
    await until(() => !c.todosEnabled);
    await before.todoOutbox.recordNote(c, const SaveNote(noteId: 'link', url: url));
    final cmd = SaveNote(noteId: 'write', markdown: '标题\n正文', projects: [noteProject(c, c.projects.first)]);
    await before.todoOutbox.recordNote(c, cmd);
    expect(desk.commands.whereType<SaveNote>(), isEmpty);
    before.dispose();
    final after = await Computers.load();
    addTearDown(() async {
      after.dispose();
      await desk.host.close();
    });
    expect(after.pendingNotes.last.command.toJson(), cmd.toJson());
    final host = after.todoHosts.single;
    expect(host.notes.keys, ['old']);
    expect(after.todoOutbox.initial([host])?.$2, isNull);
    expect(after.todoOutbox.initial([host], note: true)?.$2?.id, c.projects.first.id);
    reconnect();
    await until(() => host.todosEnabled);
    after.todoOutbox.send(host);
    await until(() => after.pendingNotes.isEmpty);
    expect(desk.commands.whereType<SaveNote>().map((cmd) => cmd.noteId), unorderedEquals(['link', 'write']));
    expect((await TodoOutbox.load(after.vault)).notes, isEmpty);
  });

  test('只移除完整链接，保留同前缀网址、说明和其他属性，空标题取笔记标题', () {
    expect(linkTodo(todo('按 $url 改', '$url/b'), url, note('n'))!.toJson(), {
      'type': 'UpdateTodo',
      'todoId': 't',
      'title': '按 改',
      'noteId': 'n',
    });
    expect(linkTodo(todo(url, url), url, note('n'))!.toJson(), {
      'type': 'UpdateTodo',
      'todoId': 't',
      'title': '文章',
      'description': null,
      'noteId': 'n',
    });
    expect(linkTodo(todo('已修改', '$url/b'), url, note('n')), isNull);
  });

  test('保存已成功但待办关联断线，重连沿用笔记 ID 并完成改写', () async {
    var first = true;
    final desk = await start(
      answer: (req) {
        if (req.command is UpdateTodo && first) {
          first = false;
          return const NoteUpdated(noteId: 'unused');
        }
        return null;
      },
    );
    final computers = await pairAll([desk]);
    final c = computers.all.single;
    await until(() => c.todos.isNotEmpty);
    await computers.todoOutbox.recordNote(
      c,
      const SaveNote(noteId: 'same', url: url),
      todoId: 't',
      link: url,
    );
    await until(() => !first);
    final reconnect = desk.cut();
    await until(() => !c.todosEnabled && computers.todoOutbox.sending.isEmpty);
    reconnect();
    await until(() => computers.pendingNotes.isEmpty);
    expect(desk.commands.whereType<SaveNote>().map((cmd) => cmd.noteId), ['same', 'same']);
    final update = desk.commands.whereType<UpdateTodo>().last;
    expect(update.noteId?.value, 'same');
    expect(update.title, '文章');
    expect(desk.commands.whereType<DeleteTodo>(), isEmpty);
  });

  test('笔记和草稿图片走各自的相对路径，拒绝外网、越界路径和混合来源', () async {
    final desk = await start(
      answer: (req) {
        if (req.command case ReadArtifactFile(:final offset)) {
          return Response(
            requestId: req.requestId,
            result: ArtifactFileData(
              version: 'v',
              mimeType: 'image/png',
              size: 2,
              offset: offset ?? 0,
              data: offset == null ? 'AQ==' : 'Ag==',
            ),
          );
        }
        return null;
      },
    );
    final c = (await pairAll([desk])).all.single;
    await until(() => c.todosEnabled);
    for (final path in [url, '../a', '//example.org/x', 'data:image/png,x']) {
      await expectLater(readNoteImage(c.client, path, noteId: 'n'), throwsA(ArtifactProblem.failed));
    }
    await expectLater(readNoteImage(c.client, 'a', noteId: 'n', draftId: 'd'), throwsA(ArtifactProblem.failed));
    expect((await readNoteImage(c.client, 'img/a', noteId: 'n')).bytes, [1, 2]);
    await readNoteImage(c.client, 'img/a', draftId: 'd');
    final reads = desk.commands.whereType<ReadArtifactFile>().toList();
    expect(reads, hasLength(4));
    expect(reads.every((r) => r.source == ReadArtifactFileSource.note), isTrue);
    expect(reads.first.noteId, 'n');
    expect(reads.last.draftId, 'd');
    expect(reads.last.version, 'v');
  });
}
