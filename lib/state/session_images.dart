import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../connection/image_client_web.dart' if (dart.library.io) '../connection/image_client_io.dart';

enum MediaProblem implements Exception { ordinary, tooLarge }

const _maxSize = 20 * 1024 * 1024;
final imagePath = RegExp(r'\.(png|webp|gif|jpe?g)$', caseSensitive: false);

bool isExternalImageUrl(Uri url) =>
    (url.scheme == 'https' || url.scheme == 'http') &&
    url.host.isNotEmpty &&
    url.userInfo.isEmpty &&
    !url.hasPort &&
    url.toString().length <= 8192;

/// 仅使用当前对话的连接。工具图片用条目 ID 请求，由电脑核对当时的读取记录。
class SessionImages {
  SessionImages(this._client, this._sessionId);

  final DaemonClient _client;
  final String _sessionId;

  bool get supported => _client.supports((f) => f.sessionImages);

  Future<({Uint8List bytes, String version})> read({
    String? path,
    String? replyId,
    String? itemId,
    int? contentIndex,
    String? version,
    required bool Function() active,
  }) async {
    Uint8List? result;
    var offset = 0;
    SessionImageData? first;
    do {
      if (!active()) throw const Disconnected();
      if (_client.ordinary) throw MediaProblem.ordinary;
      final part = await _client.request<SessionImageData>(
        ReadSessionImage(
          sessionId: _sessionId,
          path: path,
          replyId: replyId,
          itemId: itemId,
          contentIndex: contentIndex,
          version: version,
          offset: version == null ? null : offset,
        ),
      );
      if (part.size > _maxSize) throw MediaProblem.tooLarge;
      first ??= part;
      final bytes = base64Decode(part.data);
      if (part.version.isEmpty ||
          version != null && part.version != version ||
          part.size != first.size ||
          part.mimeType != first.mimeType ||
          part.offset != offset ||
          bytes.isEmpty ||
          bytes.length > 512 * 1024 ||
          part.offset + bytes.length > part.size ||
          version == null && bytes.length != part.size) {
        throw const FormatException('Invalid image data');
      }
      if (bytes.length == part.size) return (bytes: bytes, version: first.version);
      result ??= Uint8List(part.size);
      result.setRange(offset, offset + bytes.length, bytes);
      offset += bytes.length;
    } while (offset < first.size);
    return (bytes: result, version: first.version);
  }

  // 同一台电脑的会话共用，缓存进行中的读取，预览和保存不用再传一遍。
  static final _files = Expando<Map<(String, int), Future<Uint8List>>>();
  Future<void> _thumbnails = Future.value();

  /// 一条消息最多有 20 张图片，逐张取，已经滚走的跳过。
  Future<Uint8List> thumbnail(Attachment file, bool Function() active) {
    final next = _thumbnails.then((_) {
      if (!active()) throw const Disconnected();
      return attachment(file);
    });
    _thumbnails = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<Uint8List> attachment(Attachment file) async {
    if (file.size > _maxSize) throw MediaProblem.tooLarge;
    if (file.size < 0) throw const FormatException('Invalid attachment size');
    final cache = _files[_client] ??= {};
    final key = (file.id, file.size);
    final result = cache.remove(key) ?? _readAttachment(file);
    cache[key] = result;
    var size = cache.keys.fold<int>(0, (sum, key) => sum + key.$2);
    while (size > 32 * 1024 * 1024 || cache.length > 32) {
      final oldest = cache.keys.first;
      size -= oldest.$2;
      cache.remove(oldest);
    }
    try {
      return await result;
    } catch (_) {
      if (cache[key] == result) cache.remove(key);
      rethrow;
    }
  }

  Future<Uint8List> _readAttachment(Attachment file) async {
    var offset = 0;
    Uint8List? result;
    do {
      if (_client.ordinary) throw MediaProblem.ordinary;
      final part = await _client.request<AttachmentData>(ReadAttachment(attachmentId: file.id, offset: offset));
      final bytes = base64Decode(part.data);
      if (part.attachment.id != file.id ||
          part.attachment.size != file.size ||
          part.offset != offset ||
          bytes.isEmpty && offset < file.size ||
          bytes.length > 512 * 1024 ||
          offset + bytes.length > file.size) {
        throw const FormatException('Invalid attachment data');
      }
      if (bytes.length == file.size) return bytes;
      result ??= Uint8List(file.size);
      result.setRange(offset, offset + bytes.length, bytes);
      offset += bytes.length;
    } while (offset < file.size);
    return result;
  }
}

class ExternalImages {
  @visibleForTesting
  http.Client Function() createClient = createImageClient;

  /// 外部图片进入视口后在本设备加载。每次跳转重新校验地址，不转发登录信息。
  Future<Uint8List> loadExternalImage(Uri url) async {
    final client = createClient();
    try {
      return await _fetch(client, url).timeout(const Duration(seconds: 15));
    } finally {
      client.close();
    }
  }

  Future<Uint8List> _fetch(http.Client client, Uri url) async {
    for (var hop = 0; hop < 4; hop++) {
      if (!isExternalImageUrl(url)) throw const FormatException('Invalid image URL');
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..persistentConnection = false
        ..headers['accept'] = 'image/png,image/jpeg,image/gif,image/webp';
      final response = await client.send(request);
      final location = response.headers['location'];
      if (const {301, 302, 303, 307, 308}.contains(response.statusCode) && location != null) {
        await response.stream.listen(null).cancel();
        final next = url.resolve(location);
        if (url.scheme == 'https' && next.scheme != 'https') throw const FormatException('Insecure redirect');
        url = next;
        continue;
      }
      final type = response.headers['content-type']?.split(';').first.trim().toLowerCase();
      if ((response.contentLength ?? 0) > _maxSize) throw MediaProblem.tooLarge;
      if (response.statusCode != 200 || !SessionImageDataMimeType.values.any((value) => value.value == type)) {
        throw const FormatException('Invalid image response');
      }
      final result = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (result.length + chunk.length > _maxSize) throw MediaProblem.tooLarge;
        result.add(chunk);
      }
      return result.takeBytes();
    }
    throw const FormatException('Too many image redirects');
  }
}
