import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'computer.dart';
import 'todos.dart';

/// 项目筛选以本机同仓库为先。没有筛选时，只考虑笔记仍关联的项目。
Future<TodoTarget> noteTarget(Computer source, NoteSummary note, Iterable<Computer> hosts, String? filter) async {
  final all = [source, ...hosts.where((c) => c != source)];
  final selected = workbenchProjects(all)[filter];
  if (selected != null) return selected;
  final archived = <Computer, List<Session>>{};
  final recent = [...note.sessions]..sort((a, b) => b.usedAt.compareTo(a.usedAt));
  for (final ref in recent) {
    final c = all.where((c) => c.host.deviceId == ref.deviceId).firstOrNull;
    if (c == null || !note.projects.any((p) => p.deviceId == ref.deviceId)) continue;
    var session = c.find(ref.sessionId, on: c)?.session;
    // 归档的对话不在侧栏里，每台电脑只查一次。
    if (session == null && c.usable) {
      archived[c] ??= (await c.client.request<ListSessionsResult>(const ListSessions(includeArchived: true))).sessions;
      session = archived[c]!.where((s) => s.id == ref.sessionId).firstOrNull;
    }
    final id = session?.projectId;
    if (id == null || !note.projects.any((p) => p.deviceId == ref.deviceId && p.projectId == id)) {
      continue;
    }
    final project = projectOf(c, id);
    if (project != null) return (c, project);
  }
  return (source, null);
}

WorkbenchProject noteProject(Computer c, Project p) =>
    WorkbenchProject(deviceId: c.host.deviceId, projectId: p.id, name: p.name);

/// 取消只通知服务端；请求编号还要在本地核对，避免迟到的结果覆盖新的网址。
class NoteFetch {
  String? _id;
  DaemonClient? _client;
  NotePreview? preview;
  Exception? error;
  NoteFetchMethod? method;
  bool get busy => _id != null;

  NoteFetchMethod get alternative => switch ((method, error)) {
    (NoteFetchMethod.firecrawl, _) ||
    (_, RequestFailed(error: CommandError(code: 'FirecrawlNotConfigured'))) => NoteFetchMethod.local,
    _ => NoteFetchMethod.firecrawl,
  };

  void cancel() {
    if (_id case final id?) _client!.cancel(id);
    _id = null;
    preview = null;
    error = null;
    method = null;
  }

  Future<void> fetch(Computer c, String url, {NoteFetchMethod? use}) async {
    cancel();
    if (!c.todosEnabled) return;
    _client = c.client;
    final id = _id = newRequestId();
    method = use;
    try {
      final result = await c.client.request<NotePreview>(
        FetchNote(url: url, method: use),
        requestId: id,
      );
      if (id != _id) return;
      preview = result;
      method = result.method;
    } on Exception catch (e) {
      if (id != _id) return;
      error = e;
    } finally {
      if (id == _id) _id = null;
    }
  }
}

final _url = RegExp(r'https?://[^\s<>，。！？、；“”）]+', caseSensitive: false);

Iterable<({int start, String url})> todoLinks(String text) sync* {
  for (final match in _url.allMatches(text)) {
    final raw = match[0]!.replaceFirst(RegExp(r'[.,;:!?\)\]]+$'), '');
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.host.isNotEmpty && uri.userInfo.isEmpty) yield (start: match.start, url: raw);
  }
}

/// 只移除选中的完整网址，别误删以它开头的另一个网址。保留其他端改过的字段。
UpdateTodo? linkTodo(TodoSummary todo, String url, NoteSummary note) {
  String without(String text) {
    final original = text;
    for (final link in todoLinks(text).toList().reversed) {
      if (link.url != url) continue;
      final before = text.substring(0, link.start);
      var after = text.substring(link.start + url.length);
      if (before.endsWith(' ') && after.startsWith(' ')) after = after.trimLeft();
      text = before + after;
    }
    return text == original ? original : text.trim();
  }

  final title = without(todo.title);
  final description = todo.description == null ? null : without(todo.description!);
  if (title == todo.title && description == todo.description) return null;
  return UpdateTodo(
    todoId: todo.id,
    noteId: Nullable(note.id),
    title: title == todo.title
        ? null
        : title.isEmpty
        ? note.title
        : title,
    description: description == todo.description ? null : Nullable(description == '' ? null : description),
  );
}
