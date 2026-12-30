import 'dart:async';
import 'dart:convert';

import 'package:tenon_protocol/tenon_protocol.dart';

import 'local_file_web.dart' if (dart.library.io) 'cache_file_io.dart';
import 'vault.dart';

/// 每台电脑一份。只用于启动时展示，不参与订阅、续传或待发消息核对。
class ContentCache {
  ContentCache(this._vault, PairedHost host) : _name = 'chats-${base64Url.encode(host.publicKey)}.json';

  final Vault _vault;
  final String _name;
  static const _version = 2;

  /// 按打开顺序排列，后台订阅更新内容不改变顺序。
  final pages = <String, Snapshot?>{};
  Timer? _timer;
  Future<void> _writing = Future.value();
  bool _closed = false;
  late Map<String, Object?> Function() snapshot;

  Future<
    ({
      List<Project> projects,
      ListSessionsResult chats,
      Map<String, String> harnesses,
      Set<String> coordinators,
      List<TodoSummary>? todos,
      List<NoteSummary>? notes,
      List<ArtifactSummary>? artifacts,
    })?
  >
  read() async {
    if (!_vault.keeps) return null;
    try {
      final bytes = await readLocal(_name);
      if (bytes == null) return null;
      final json = jsonDecode(utf8.decode(bytes)) as Map;
      if (json['version'] != _version) return null;
      final lists = (
        notes: (json['notes'] as List?)?.map(NoteSummary.fromJson).toList(),
        todos: (json['todos'] as List?)?.map(TodoSummary.fromJson).toList(),
        artifacts: (json['artifacts'] as List?)?.map(ArtifactSummary.fromJson).toList(),
        projects: (json['projects'] as List).map(Project.fromJson).toList(),
        chats: ListSessionsResult.fromJson(json['chats']),
        harnesses: Map<String, String>.from(json['harnesses'] as Map),
        coordinators: Set<String>.from(json['coordinators'] as List),
      );
      final saved = (json['pages'] as List).map(Snapshot.fromJson).toList();
      for (final page in saved) {
        pages[page.sessionId] = page;
      }
      return lists;
    } catch (_) {
      // 系统可随时回收缓存。损坏或读不懂的一律忽略，不记录内容。
      return null;
    }
  }

  Snapshot? opened(String id) {
    final previous = pages.remove(id);
    pages[id] = previous;
    if (pages.length > 20) pages.remove(pages.keys.first);
    changed();
    return previous;
  }

  void changed() {
    if (_closed || !_vault.keeps) return;
    // 每次重写整份文件，看着回复时不能太勤。切到后台会立即写。
    _timer ??= Timer(const Duration(seconds: 30), flush);
  }

  Future<void> flush() {
    if (_timer == null) return _writing;
    _timer!.cancel();
    _timer = null;
    return _writing = _writing.then((_) async {
      if (_closed || !_vault.keeps) return;
      try {
        final data = snapshot();
        if (data.isNotEmpty) await writeLocal(_name, utf8.encode(jsonEncode({'version': _version, ...data})));
      } catch (_) {
        // 缓存不可用不影响连接和对话。
      }
    });
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    _timer = null;
  }

  Future<void> remove() async {
    close();
    await _writing;
    if (_vault.keeps) await deleteLocal(_name).onError((_, _) {});
  }
}
