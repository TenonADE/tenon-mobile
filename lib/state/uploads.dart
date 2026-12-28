import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'picture.dart';

/// 单个照片或文件不超过这么大，一条消息不超过这么多个。
const maxUploadSize = 20 * 1024 * 1024;
const maxUploads = 20;

/// 一段的大小按原字节算，base64 后仍能放进一帧。
const _chunk = 512 * 1024;

final _pictureName = RegExp(r'\.(png|jpe?g|gif|webp|heic|heif)$', caseSensitive: false);

/// 要随消息发出的一个照片或文件。
class UploadFile {
  UploadFile(this.name, this.bytes) : id = newRequestId(), image = _pictureName.hasMatch(name);

  final String id;
  final bool image;
  String name;
  Uint8List bytes;

  /// 大图已经缩小，或不需要缩小。
  bool _prepared = false;

  /// 传了多少，传完是 null。
  double? progress = 0;

  /// 电脑没有收下，等用户重试或移除。断线不算，连上后接着传。
  bool failed = false;
}

/// 一个输入框里的照片和文件，选好后按顺序上传。
class Uploads extends ChangeNotifier {
  Uploads(this._client);

  final DaemonClient _client;
  final files = <UploadFile>[];
  bool _running = false;

  /// 现在能传。普通中转和旧版电脑不能。
  bool get supported => _client.supports((features) => features.attachments);

  /// 全部传完，可以随消息发出。
  bool get ready => files.isEmpty || supported && files.every((file) => file.progress == null);

  void add(UploadFile file) {
    files.add(file);
    notifyListeners();
    unawaited(resume());
  }

  void remove(UploadFile file) {
    files.remove(file);
    notifyListeners();
  }

  void retry(UploadFile file) {
    file.failed = false;
    notifyListeners();
    unawaited(resume());
  }

  void clear() {
    if (files.isEmpty) return;
    files.clear();
    notifyListeners();
  }

  /// 逐个传完，同一时间只处理一张大图。断线或降到普通中转时停下，连上后再调用。
  Future<void> resume() async {
    if (_running) return;
    _running = true;
    try {
      while (supported) {
        final file = files.where((file) => file.progress != null && !file.failed).firstOrNull;
        if (file == null) return;
        try {
          if (!file._prepared && file.image) {
            final (:name, :bytes) = await shrinkPicture(file.name, file.bytes);
            file
              ..name = name
              ..bytes = bytes;
          }
          file._prepared = true;
          await _upload(file);
        } on Disconnected {
          return;
        } on Exception catch (error) {
          if (!supported) return;
          debugPrint('上传 ${file.id} 失败: $error');
          file.failed = true;
        }
        notifyListeners();
      }
    } finally {
      _running = false;
    }
  }

  /// 从头问起，电脑回答已经收到多少，接着那里传。
  Future<void> _upload(UploadFile file) async {
    final UploadFile(:id, :name, :bytes) = file;
    var offset = 0;
    while (offset < bytes.length) {
      if (!files.contains(file)) return;
      final AttachmentUpload(:received) = await _client.request(
        UploadAttachment(
          attachmentId: id,
          name: name,
          size: bytes.length,
          offset: offset,
          data: base64Encode(Uint8List.sublistView(bytes, offset, min(offset + _chunk, bytes.length))),
        ),
      );
      if (received <= offset || received > bytes.length) throw const FormatException('Invalid upload progress');
      offset = received;
      file.progress = offset == bytes.length ? null : offset / bytes.length;
      notifyListeners();
    }
  }
}
