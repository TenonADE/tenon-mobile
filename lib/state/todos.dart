import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'computer.dart';
import 'notes.dart';
import 'tasks.dart';
import 'vault.dart';

/// 按协议的 Unicode 码点计数，切开长行时保留余下的文字。
({String title, String? description}) todoText(String input) {
  final text = input.trim();
  final first = text.split('\n').first;
  final title = String.fromCharCodes(first.runes.take(200));
  final rest = text.substring(title.length).trimLeft();
  return (title: title.trimRight(), description: rest.isEmpty ? null : rest);
}

typedef TodoTarget = (Computer, Project?);

String projectKey(Computer computer, Project project) {
  final repo = repositoryFolder(project);
  if (repo != null && project.repository?.repositoryKey != null) {
    return jsonEncode(['repository', project.repository!.repositoryKey, repo.$2.replaceAll('\\', '/')]);
  }
  return jsonEncode(repo == null ? ['project', computer.host.id, project.id] : ['repo', repo.$1, repo.$2]);
}

Project? projectOf(Computer computer, String? id) =>
    computer.projects.where((p) => p.id == id && p.kind != ProjectKind.scratch).firstOrNull;

/// 合并同仓库的相同子目录，保留主工作树作为这一台的代表。
Map<String, TodoTarget> workbenchProjects(Iterable<Computer> hosts, {Map<String, String> preferred = const {}}) {
  final result = <String, TodoTarget>{};
  for (final c in hosts) {
    for (final p in c.projects) {
      if (p.kind == ProjectKind.scratch) continue;
      final key = projectKey(c, p);
      final current = result[key];
      if (current == null || (current.$1 == c ? p.repository?.worktree == false : preferred[key] == c.host.id)) {
        result[key] = (c, p);
      }
    }
  }
  return result;
}

/// 另一台电脑上的同一个项目。没有就返回 null，不拿别的项目顶替。
String? sameProject(Computer from, String? projectId, Computer to) {
  final project = from.projects.where((p) => p.id == projectId).firstOrNull;
  if (project == null) return null;
  final key = projectKey(from, project);
  return to.projects.where((p) => p.kind != ProjectKind.scratch && projectKey(to, p) == key).firstOrNull?.id;
}

ResourceIssue? moveIssue(Computer from, Computer to) {
  if (from == to) return null;
  for (final c in [from, to]) {
    if (!c.usable) return ResourceIssue('offline', c.host.name);
    if (c.client.ordinary) return const ResourceIssue('relay', null);
    if (!c.client.resourceAccess || !c.client.unifiedWorkbench) {
      return ResourceIssue('PeerUnsupported', c.host.name);
    }
    if (!c.workbenchEnabled) return ResourceIssue('PluginUnavailable', c.host.name);
  }
  return null;
}

/// 导入按 ID 去重。只有目标内容一致、原条目也没再变过，才删除原件。
Future<void> moveTodo(Computer from, Computer to, UpdateTodo change) async {
  if (moveIssue(from, to) case final issue?) throw issue;
  final projectId = change.projectId!.value!;
  final get = GetTodo(todoId: change.todoId);
  final original = (await from.client.request<TodoResult>(get)).todo;
  if (original.id != change.todoId) throw const ResourceIssue('conflict', null);
  final artifact = original.artifact;
  final deviceId = artifact?.deviceId ?? from.host.deviceId;
  final next = TodoSummary(
    id: original.id,
    title: change.title ?? original.title,
    description: change.description == null ? original.description : change.description!.value,
    projectId: projectId,
    quadrant: change.quadrant == null ? original.quadrant : change.quadrant!.value,
    dueDate: change.dueDate == null ? original.dueDate : change.dueDate!.value,
    status: original.status,
    artifact: artifact == null
        ? null
        : TodoArtifact(
            id: artifact.id,
            title: artifact.title,
            deviceId: deviceId == to.host.deviceId ? null : deviceId,
          ),
    sessions: original.sessions,
    createdAt: original.createdAt,
    updatedAt: original.updatedAt,
    completedAt: original.completedAt,
  );
  // 搬回产物所在电脑时，导入结果会带上产物的最新标题。
  String content(TodoSummary? todo) {
    final json = todo?.toJson();
    (json?['artifact'] as Map<String, Object?>?)?.remove('title');
    return jsonEncode(json);
  }

  final imported = await to.writeTodo(ImportTodo(todo: next));
  final expected = content(next);
  if (content(imported) != expected) throw const ResourceIssue('conflict', null);
  try {
    final current = (await from.client.request<TodoResult>(get)).todo;
    if (content(original) != content(current) || content(to.todos[next.id]) != expected) {
      throw const ResourceIssue('conflict', null);
    }
    if (!to.workbenchEnabled) throw const Disconnected();
    await from.writeTodo(DeleteTodo(todoId: original.id));
  } on ResourceIssue {
    rethrow;
  } on Exception {
    throw ResourceIssue('partial', to.host.name);
  }
}

sealed class _Pending {
  _Pending(this.host, this.name, this.createdAt);
  final String host;
  final String name;
  final int createdAt;
  String get id;
  String? get projectId;
  Command get command;
  Map<String, Object> toJson() => {'host': host, 'name': name, 'command': command, 'createdAt': createdAt};
}

class PendingTodo extends _Pending {
  PendingTodo(super.host, super.name, this.command, super.createdAt);
  @override
  final CreateTodo command;
  @override
  String get id => command.todoId;
  @override
  String? get projectId => command.projectId;

  factory PendingTodo.fromJson(Map<String, dynamic> json) =>
      PendingTodo(json['host'], json['name'], CreateTodo.fromJson(json['command']), json['createdAt']);

  TodoSummary get summary => TodoSummary(
    id: command.todoId,
    title: command.title,
    description: command.description,
    projectId: command.projectId,
    quadrant: command.quadrant,
    dueDate: command.dueDate,
    status: TodoStatus.pending,
    sessions: const [],
    createdAt: createdAt,
    updatedAt: createdAt,
  );
}

class PendingNote extends _Pending {
  PendingNote(super.host, super.name, this.command, super.createdAt, this.todoId, this.link);
  @override
  final SaveNote command;
  final String? todoId;
  final String? link;
  bool get fromTodo => todoId != null && link == null;
  @override
  String get id => command.artifactId;
  @override
  String? get projectId => command.projectId;

  factory PendingNote.fromJson(Map<String, dynamic> json) => PendingNote(
    json['host'],
    json['name'],
    SaveNote.fromJson(json['command']),
    json['createdAt'],
    json['todoId'],
    json['link'],
  );

  @override
  Map<String, Object> toJson() => {...super.toJson(), 'todoId': ?todoId, 'link': ?link};

  ArtifactSummary get summary {
    final text = todoText(command.markdown);
    return ArtifactSummary(
      id: id,
      title: command.title ?? text.title,
      summary: text.description,
      kind: ArtifactKind.note,
      url: command.url,
      projectId: projectId,
      entry: 'note.md',
      latestVersion: 1,
      fileCount: 1,
      totalBytes: utf8.encode(command.markdown).length,
      sessions: const [],
      createdAt: createdAt,
      updatedAt: createdAt,
    );
  }
}

/// 待办、笔记只排队新建。先落盘再发送，回执丢失时沿用原 ID 重试。
class TodoOutbox extends ChangeNotifier {
  TodoOutbox._(this._vault);

  static Future<TodoOutbox> load(Vault vault) async {
    final data = await vault.todoOutbox();
    final box = TodoOutbox._(vault)
      .._host = data['host'] as String?
      .._project = data['project'] as String?
      .._noteHost = data['noteHost'] as String?
      .._noteProject = data['noteProject'] as String?
      .._notePreferred = Map.from(data['notePreferred'] as Map? ?? {})
      .._preferred = Map.from(data['preferred'] as Map? ?? {});
    for (final raw in data['items'] as List? ?? []) {
      final command = raw['command'];
      if (command['type'] == 'SaveNote' && command['artifactId'] == null) {
        // 旧预览编号不能再换取正文。保留可直接发送的正文、网址和原来的待办关联。
        final markdown = command['markdown'] ?? command['url'];
        if (markdown == null) continue;
        raw['command'] = SaveNote(
          artifactId: command['noteId'],
          markdown: markdown,
          title: command['title'],
          url: noteUrlTooLong(command['url']) ? null : command['url'],
          projectId: (command['projects'] as List?)?.firstOrNull?['projectId'],
        ).toJson();
      }
      final item = command['type'] == 'SaveNote' ? PendingNote.fromJson(raw) : PendingTodo.fromJson(raw);
      box._items[item.id] = item;
    }
    return box;
  }

  final Vault _vault;
  String? _host;
  String? _project;
  Map<String, String> _preferred = {};
  String? _noteHost;
  String? _noteProject;
  Map<String, String> _notePreferred = {};
  Map<String, _Pending> _items = {};
  Iterable<PendingTodo> get items => _items.values.whereType<PendingTodo>();
  Iterable<PendingNote> get notes => _items.values.whereType<PendingNote>();
  final sending = <String>{};
  final errors = <String, String>{};
  Future<void> _writes = Future.value();

  TodoTarget? initial(List<Computer> hosts, {bool note = false}) {
    if (hosts.isEmpty) return null;
    final last = hosts.where((c) => c.host.id == (note ? _noteHost : _host)).firstOrNull;
    if (last != null) return (last, projectOf(last, note ? _noteProject : _project));
    return (hosts.where((c) => c.workbenchEnabled).firstOrNull ?? hosts.first, null);
  }

  Map<String, TodoTarget> projects(List<Computer> hosts, {bool note = false}) =>
      workbenchProjects(hosts, preferred: note ? _notePreferred : _preferred);

  PendingNote? conversion(Computer c, String todoId) =>
      notes.where((n) => n.host == c.host.id && n.todoId == todoId).firstOrNull;

  // 入队落盘前也可能再次点到。落盘后由 sending 按产物 ID 防重，断线重发沿用同一条。
  final _converting = <(String, String)>{};
  Future<void> saveTodoAsNote(Computer c, String todoId) async {
    final todo = c.todos[todoId];
    if (!c.workbenchEnabled || c.loadingTodos || c.todosFailed || todo == null || todo.artifact != null) return;
    final key = (c.host.id, todoId);
    if (!_converting.add(key)) return;
    try {
      var item = conversion(c, todoId);
      if (item == null) {
        final body = todo.description;
        final command = SaveNote(
          artifactId: newUuid(),
          title: todo.title,
          projectId: todo.projectId,
          markdown: body == null || body.trim().isEmpty ? todo.title : body,
        );
        item = PendingNote(c.host.id, c.host.name, command, DateTime.now().millisecondsSinceEpoch, todoId, null);
        await _save(item.id, item, null);
      }
      if (c.workbenchEnabled && !c.loadingTodos && !c.todosFailed && sending.add(item.id)) {
        errors.remove(item.id);
        await _send(c, item);
      }
    } finally {
      _converting.remove(key);
    }
  }

  Future<void> recordNote(Computer c, SaveNote command, {String? todoId, String? link}) async {
    final item = PendingNote(c.host.id, c.host.name, command, DateTime.now().millisecondsSinceEpoch, todoId, link);
    final p = projectOf(c, item.projectId);
    await _save(item.id, item, p == null ? null : projectKey(c, p));
    send(c);
  }

  Future<void> record(Computer c, CreateTodo command) async {
    final item = PendingTodo(c.host.id, c.host.name, command, DateTime.now().millisecondsSinceEpoch);
    final p = projectOf(c, command.projectId);
    await _save(command.todoId, item, p == null ? null : projectKey(c, p));
    send(c);
  }

  Future<void> discard(String id) => _save(id, null, null);

  Future<void> _save(String id, _Pending? item, String? key) {
    final write = _writes.then((_) async {
      final next = {..._items}..remove(id);
      if (item != null) next[id] = item;
      final host = item is PendingTodo ? item.host : _host;
      final project = item is PendingTodo ? item.projectId : _project;
      final rememberNote = item is PendingNote && !item.fromTodo;
      final noteHost = rememberNote ? item.host : _noteHost;
      final noteProject = rememberNote ? item.projectId : _noteProject;
      final preferred = {..._preferred};
      final notePreferred = {..._notePreferred};
      if (key != null) (item is PendingNote ? notePreferred : preferred)[key] = item!.host;
      await _vault.saveTodoOutbox({
        'items': next.values.toList(),
        'host': ?host,
        'project': ?project,
        'preferred': preferred,
        'noteHost': ?noteHost,
        'noteProject': ?noteProject,
        'notePreferred': notePreferred,
      });
      _host = host;
      _project = project;
      _preferred = preferred;
      _noteHost = noteHost;
      _noteProject = noteProject;
      _notePreferred = notePreferred;
      _items = next;
      errors.remove(id);
      notifyListeners();
    });
    // 单次写入的错误交给调用者，后续操作仍能继续。
    _writes = write.catchError((Object _) {});
    return write;
  }

  void send(Computer c) {
    if (!c.workbenchEnabled) return;
    for (final item in _items.values.where((i) => i.host == c.host.id)) {
      if (item is PendingNote && item.todoId != null && (c.loadingTodos || c.todosFailed)) continue;
      final id = item.id;
      if (!sending.add(id)) continue;
      errors.remove(id);
      unawaited(_send(c, item));
    }
  }

  Future<void> _send(Computer c, _Pending item) async {
    final id = item.id;
    try {
      switch (item) {
        case PendingTodo():
          await c.writeTodo(item.command);
        case PendingNote():
          // 不覆盖另一端在转换或重试期间新加的关联。直接转换只写关联，保留原待办的文字。
          final before = c.todos[item.todoId];
          if (item.fromTodo && (before == null || before.artifact != null)) break;
          final note = await c.writeArtifact(item.command);
          final todo = c.todos[item.todoId];
          if (todo != null && todo.artifact == null) {
            final update = item.fromTodo
                ? UpdateTodo(todoId: todo.id, artifactId: Nullable(note.id))
                : linkTodo(todo, item.link!, note);
            if (update != null) await c.writeTodo(update);
          }
      }
      if (_items[id] == item) await discard(id);
    } on Disconnected {
      // 下次连上由 onTodosReady 再送。
    } on Exception catch (error) {
      errors[id] = '$error';
    } finally {
      sending.remove(id);
      notifyListeners();
    }
  }
}
