import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'artifact_files.dart';
import 'computer.dart';
import 'todos.dart';

TodoTarget artifactTarget(Computer source, String? projectId, Iterable<Computer> hosts, String? filter) =>
    workbenchProjects([source, ...hosts.where((c) => c != source)])[filter] ?? (source, projectOf(source, projectId));

/// 编辑器打开的正文可能来自历史版本，恢复的草稿也可能基于另一版。
class NoteEdit {
  NoteEdit(this.computer, this.opened, this.openedVersion, this.openedMarkdown) : _latest = opened.latestVersion {
    _draft = computer.noteDraft(_key);
    if (_draft != null && _same(title, markdown)) discard();
    restored = _draft != null;
  }

  final Computer computer;
  final ArtifactDetail opened;
  final int openedVersion;
  final String openedMarkdown;
  int _latest;
  Map<String, dynamic>? _draft;
  bool restored = false;

  String get _key => 'edit:${opened.id}';
  bool get changed => _draft != null;
  String get title => _draft?['title'] ?? opened.title;
  String get markdown => _draft?['markdown'] ?? openedMarkdown;
  int get version => _draft?['version'] ?? openedVersion;
  bool get newer => _latest > version || (computer.artifacts[opened.id]?.latestVersion ?? 0) > version;

  bool _same(String name, String body) => name.trim() == opened.title && body == openedMarkdown;

  void update(String name, String body) {
    if (_same(name, body)) {
      discard();
      return;
    }
    _draft = {
      'version': version,
      'originalTitle': _draft?['originalTitle'] ?? opened.title,
      'title': name,
      'markdown': body,
    };
    computer.saveNoteDraft(_key, _draft);
  }

  void discard() {
    _draft = null;
    restored = false;
    computer.saveNoteDraft(_key, null);
  }

  /// 仅在用户确认后以刚看到的版本重发。确认期间又有更新时，仍需重新决定。
  Future<bool> save(Future<bool> Function(ArtifactDetail) confirm) async {
    if (!changed) return false;
    var expected = version;
    while (true) {
      try {
        await computer.writeArtifact(
          UpdateArtifact(
            artifactId: opened.id,
            expectedVersion: expected,
            markdown: markdown,
            title: title.trim() == _draft!['originalTitle'] ? null : title.trim(),
          ),
        );
        discard();
        return true;
      } on RequestFailed catch (error) {
        if (!error.isCode('ArtifactChanged')) rethrow;
        final latest = await getArtifact(computer.client, opened.id);
        _latest = latest.latestVersion;
        if (!await confirm(latest)) return false;
        expected = latest.latestVersion;
      }
    }
  }
}

bool noteUrlTooLong(String? url) => url != null && url.runes.length > 4096;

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
    if (!c.workbenchEnabled || noteUrlTooLong(url)) return;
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
UpdateTodo? linkTodo(TodoSummary todo, String url, ArtifactSummary note) {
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
    artifactId: Nullable(note.id),
    title: title == todo.title
        ? null
        : title.isEmpty
        ? note.title
        : title,
    description: description == todo.description ? null : Nullable(description == '' ? null : description),
  );
}

// 手写时后台会把首行作为标题。阅读时只显示一次，编辑仍保留完整 Markdown。
String noteContent(String markdown, String title) {
  final end = markdown.indexOf('\n');
  if (end < 0) return markdown;
  final first = markdown.substring(0, end).trim().replaceFirst(RegExp(r'^#+\s*'), '');
  return first == title && markdown.substring(end + 1).trim().isNotEmpty
      ? markdown.substring(end + 1).replaceFirst(RegExp(r'^(?:[ \t]*\r?\n)+'), '')
      : markdown;
}
