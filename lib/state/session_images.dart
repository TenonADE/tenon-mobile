import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../connection/image_client_web.dart' if (dart.library.io) '../connection/image_client_io.dart';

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
    String? itemId,
    int? contentIndex,
    String? version,
    required bool Function() active,
  }) async {
    final result = BytesBuilder(copy: false);
    SessionImageData? first;
    do {
      if (!active()) throw const Disconnected();
      final part = await _client.request<SessionImageData>(
        ReadSessionImage(
          sessionId: _sessionId,
          path: path,
          itemId: itemId,
          contentIndex: contentIndex,
          version: version,
          offset: version == null ? null : result.length,
        ),
      );
      first ??= part;
      final bytes = base64Decode(part.data);
      if (part.version.isEmpty ||
          version != null && part.version != version ||
          part.size != first.size ||
          part.mimeType != first.mimeType ||
          part.size > _maxSize ||
          part.offset != result.length ||
          bytes.isEmpty ||
          bytes.length > 512 * 1024 ||
          part.offset + bytes.length > part.size ||
          version == null && bytes.length != part.size) {
        throw const FormatException('Invalid image data');
      }
      result.add(bytes);
    } while (result.length < first.size);
    return (bytes: result.takeBytes(), version: first.version);
  }

  @visibleForTesting
  http.Client Function() createClient = createImageClient;

  /// 外部图片由用户点按后在本设备加载。每次跳转重新校验地址，不转发登录信息。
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
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > _maxSize ||
          !SessionImageDataMimeType.values.any((value) => value.value == type)) {
        throw const FormatException('Invalid image response');
      }
      final result = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (result.length + chunk.length > _maxSize) throw const FormatException('Image too large');
        result.add(chunk);
      }
      return result.takeBytes();
    }
    throw const FormatException('Too many image redirects');
  }
}
