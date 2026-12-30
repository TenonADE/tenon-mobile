import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'computer.dart';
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

class PendingTodo {
  PendingTodo(this.host, this.name, this.command, this.createdAt);
  final String host;
  final String name;
  final CreateTodo command;
  final int createdAt;

  factory PendingTodo.fromJson(Map<String, dynamic> json) =>
      PendingTodo(json['host'], json['name'], CreateTodo.fromJson(json['command']), json['createdAt']);

  Map<String, Object> toJson() => {'host': host, 'name': name, 'command': command, 'createdAt': createdAt};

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

/// 只排队新建。先落盘再发送，回执丢失时用同一条 CreateTodo 重试。
class TodoOutbox extends ChangeNotifier {
  TodoOutbox._(this._vault);

  static Future<TodoOutbox> load(Vault vault) async {
    final data = await vault.todoOutbox();
    final box = TodoOutbox._(vault)
      .._host = data['host'] as String?
      .._project = data['project'] as String?
      .._preferred = Map.from(data['preferred'] as Map? ?? {});
    for (final raw in data['items'] as List? ?? []) {
      final item = PendingTodo.fromJson(raw);
      box._items[item.command.todoId] = item;
    }
    return box;
  }

  final Vault _vault;
  String? _host;
  String? _project;
  Map<String, String> _preferred = {};
  Map<String, PendingTodo> _items = {};
  Iterable<PendingTodo> get items => _items.values;
  final sending = <String>{};
  final errors = <String, String>{};
  Future<void> _writes = Future.value();

  TodoTarget? initial(List<Computer> hosts) {
    if (hosts.isEmpty) return null;
    final last = hosts.where((c) => c.host.id == _host).firstOrNull;
    if (last != null) return (last, projectOf(last, _project));
    return (hosts.where((c) => c.todosEnabled).firstOrNull ?? hosts.first, null);
  }

  Map<String, TodoTarget> projects(List<Computer> hosts) => workbenchProjects(hosts, preferred: _preferred);

  Future<void> record(Computer c, CreateTodo command) async {
    final item = PendingTodo(c.host.id, c.host.name, command, DateTime.now().millisecondsSinceEpoch);
    final p = projectOf(c, command.projectId);
    await _save(command.todoId, item, p == null ? null : projectKey(c, p));
    send(c);
  }

  Future<void> discard(String id) => _save(id, null, null);

  Future<void> _save(String id, PendingTodo? item, String? key) {
    final write = _writes.then((_) async {
      final next = {..._items}..remove(id);
      if (item != null) next[id] = item;
      final host = item?.host ?? _host;
      final project = item == null ? _project : item.command.projectId;
      final preferred = {..._preferred};
      if (key != null) preferred[key] = item!.host;
      await _vault.saveTodoOutbox({
        'items': next.values.toList(),
        'host': ?host,
        'project': ?project,
        'preferred': preferred,
      });
      _host = host;
      _project = project;
      _preferred = preferred;
      _items = next;
      errors.remove(id);
      notifyListeners();
    });
    // 单次写入的错误交给调用者，后续操作仍能继续。
    _writes = write.catchError((Object _) {});
    return write;
  }

  void send(Computer c) {
    if (!c.todosEnabled) return;
    for (final item in items.where((i) => i.host == c.host.id)) {
      final id = item.command.todoId;
      if (!sending.add(id)) continue;
      errors.remove(id);
      unawaited(_send(c, item));
    }
  }

  Future<void> _send(Computer c, PendingTodo item) async {
    final id = item.command.todoId;
    try {
      await c.writeTodo(item.command);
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
