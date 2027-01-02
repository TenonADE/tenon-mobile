import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';

enum ArtifactProblem implements Exception {
  offline,
  ordinary,
  outdated,
  disabled,
  tooLarge,
  failed,
  sandbox,
  unsupported,
}

ArtifactProblem? artifactProblem(ConnectionStatus status, DaemonClient client, {bool snapshot = false}) {
  if (status == ConnectionStatus.incompatible) return ArtifactProblem.outdated;
  if (status != ConnectionStatus.open) return ArtifactProblem.offline;
  if (client.ordinary) return ArtifactProblem.ordinary;
  if (snapshot && !client.unifiedWorkbench) return ArtifactProblem.outdated;
  if (!client.supports((f) => f.artifactFiles)) return ArtifactProblem.outdated;
  return null;
}

// 浏览器已解析相对 URL，桥只传解码一次的路径，不接受另一层编码的目录跳转。
String? artifactPath(String raw) {
  final path = raw.replaceFirst(RegExp(r'^(\./)+'), '');
  if (path.isEmpty ||
      path.length > 4096 ||
      path.startsWith('~') ||
      path.contains(RegExp(r'[:\\\x00-\x1f]|%(2e|2f|5c|00)', caseSensitive: false)) ||
      path.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) {
    return null;
  }
  return path;
}

String? artifactRequestPath(String activeOpenId, Object? openId, Object? path) =>
    activeOpenId.isNotEmpty && openId == activeOpenId && path is String ? artifactPath(path) : null;

typedef ArtifactFile = ({Uint8List bytes, String mimeType});
typedef _Key = ({String? sessionId, String? projectId, String? artifactId, int? artifactVersion, String path});

Future<ArtifactDetail> getArtifact(DaemonClient client, String id) async =>
    (await client.request<ArtifactDetailResult>(GetArtifact(artifactId: id))).artifact;

/// 比正在看的 [current] 新的版本，没有时为 null。
int? newerVersion(int? current, int? listed, int? fetched) {
  final latest = max(listed ?? 0, fetched ?? 0);
  return current == null || latest <= current ? null : latest;
}

Future<void> deleteArtifact(DaemonClient client, String id) async {
  await client.request<Ok>(DeleteArtifact(artifactId: id));
  clearArtifactSnapshots(client, id);
}

void clearArtifactSnapshots(DaemonClient client, String id) {
  final cache = _caches[client];
  cache?.files.removeWhere((key, _) => key.artifactId == id);
  cache?.pending.removeWhere((key, _) => key.artifactId == id);
}

const _maxSize = 20 * 1024 * 1024;
final _caches = Expando<_Cache>();

class _Cache {
  final files = <_Key, ArtifactFile>{};
  final pending = <_Key, Future<ArtifactFile>>{};

  void put(_Key key, ArtifactFile file) {
    files[key] = file;
    var size = files.values.fold<int>(0, (sum, file) => sum + file.bytes.length);
    while (size > 32 * 1024 * 1024 || files.length > 64) {
      size -= files.remove(files.keys.first)!.bytes.length;
    }
  }
}

/// 刷新整页时连同依赖一起清掉。在途读取也失效，旧页面的结果不能再写回缓存。
void clearArtifactFiles(DaemonClient client, String sessionId, {String? path, String? projectId}) {
  final cache = _caches[client];
  if (cache == null) return;
  bool matches(_Key key) =>
      key.sessionId == sessionId && (path == null || key.projectId == projectId && key.path == artifactPath(path));
  cache.files.removeWhere((key, _) => matches(key));
  cache.pending.removeWhere((key, _) => matches(key));
}

Future<ArtifactFile> readArtifactFile(
  DaemonClient client, {
  required ConnectionStatus Function() status,
  String? sessionId,
  String? artifactId,
  int? artifactVersion,
  required String path,
  String? projectId,
}) async {
  final relative = artifactPath(path);
  if (relative == null) throw ArtifactProblem.failed;
  final snapshot = artifactId != null;
  if (snapshot
      ? artifactId.isEmpty || (artifactVersion ?? 0) <= 0 || sessionId != null || projectId != null
      : sessionId == null || artifactVersion != null) {
    throw ArtifactProblem.failed;
  }
  final _Key key = (
    sessionId: sessionId,
    projectId: projectId,
    artifactId: artifactId,
    artifactVersion: artifactVersion,
    path: relative,
  );
  final cache = _caches[client] ??= _Cache();
  void check() {
    if (artifactProblem(status(), client, snapshot: snapshot) case final reason?) throw reason;
  }

  check();
  final cached = cache.files.remove(key);
  if (cached != null) return cache.files[key] = cached;
  final pending = cache.pending[key];
  if (pending != null) return pending;
  late final Future<ArtifactFile> request;
  void stillCurrent() {
    check();
    if (cache.pending[key] != request) throw ArtifactProblem.failed;
  }

  request = cache.pending[key] = Future.microtask(() async {
    try {
      for (var attempt = 0; ; attempt++) {
        try {
          final file = await _read(client, key, stillCurrent);
          stillCurrent();
          cache.put(key, file);
          return file;
        } on RequestFailed catch (error) {
          stillCurrent();
          if (attempt == 0 && error.isCode('FileChanged')) continue;
          if (error.isCode('FileTooLarge')) throw ArtifactProblem.tooLarge;
          throw ArtifactProblem.failed;
        }
      }
    } on Disconnected {
      throw ArtifactProblem.offline;
    } on FormatException {
      throw ArtifactProblem.failed;
    } finally {
      if (cache.pending[key] == request) cache.pending.remove(key);
    }
  });
  return request;
}

Future<ArtifactFile> _read(DaemonClient client, _Key key, void Function() check) async {
  ArtifactFileData? first;
  Uint8List? buffer;
  var offset = 0;
  do {
    check();
    final part = await client.request<ArtifactFileData>(
      ReadArtifactFile(
        sessionId: key.sessionId,
        source: key.artifactId == null ? ReadArtifactFileSource.file : ReadArtifactFileSource.artifact,
        artifactId: key.artifactId,
        artifactVersion: key.artifactVersion,
        projectId: key.projectId,
        path: key.path,
        version: first?.version,
        offset: first == null ? null : offset,
      ),
    );
    check();
    if (part.size > _maxSize) throw ArtifactProblem.tooLarge;
    first ??= part;
    if (part.size < 0 ||
        part.size != first.size ||
        part.offset != offset ||
        part.version.isEmpty ||
        part.version.length > 128 ||
        part.version != first.version ||
        part.mimeType.isEmpty ||
        part.mimeType.length > 256 ||
        part.mimeType.contains(RegExp(r'[\r\n]')) ||
        part.mimeType != first.mimeType ||
        part.data.length > 699052) {
      throw ArtifactProblem.failed;
    }
    final bytes = base64Decode(part.data);
    if (bytes.length > 512 * 1024 || offset + bytes.length > part.size || bytes.isEmpty && part.size != 0) {
      throw ArtifactProblem.failed;
    }
    if (bytes.length == part.size) return (bytes: bytes, mimeType: part.mimeType);
    buffer ??= Uint8List(part.size);
    buffer.setRange(offset, offset + bytes.length, bytes);
    offset += bytes.length;
  } while (offset < first.size);
  return (bytes: buffer, mimeType: first.mimeType);
}
