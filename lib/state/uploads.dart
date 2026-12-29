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

final _pictureName = RegExp(r'\.(png|apng|jpe?g|gif|webp|heic|heif|avif|bmp|tiff?|ico)$', caseSensitive: false);

/// 要随消息发出的一个照片或文件。
class UploadFile {
  UploadFile(this.name, this.bytes) : progress = 0, id = newUuid(), image = _pictureName.hasMatch(name), isText = false;

  UploadFile.text(this.name, String text, {String? attachmentId})
    : id = attachmentId ?? newUuid(),
      bytes = utf8.encode(text),
      image = false,
      progress = 0,
      isText = true;

  final bool isText;
  bool get save => progress == null || isText;

  factory UploadFile.fromJson(Map<String, dynamic> data) => data['text'] == null
      ? UploadFile.uploaded(data['id'], data['name'])
      : UploadFile.text(data['name'], data['text'], attachmentId: data['id']);

  /// 已上传的附件只需要电脑上的 ID。重启后没有本地缩略图，用文件名显示。
  UploadFile.uploaded(this.id, this.name) : isText = false, image = false, bytes = Uint8List(0), progress = null;

  Map<String, String> toJson() => {'id': id, 'name': name, if (isText && progress != null) 'text': utf8.decode(bytes)};

  final String id;
  final bool image;
  String name;
  Uint8List bytes;

  /// 大图已经缩小，或不需要缩小。
  bool _prepared = false;

  /// 传了多少，传完是 null。
  double? progress;

  /// 电脑没有收下，等用户重试或移除。断线不算，连上后接着传。
  bool failed = false;
}

/// 一个输入框里的照片和文件，选好后按顺序上传。
class Uploads extends ChangeNotifier {
  Uploads(this._client);

  final DaemonClient _client;
  final files = <UploadFile>[];
  UploadFile? _running;
  List<UploadFile> get savedFiles => files.where((file) => file.save).toList();

  bool addText(String text, String base) {
    if (!_connected || files.length >= maxUploads) return false;
    var name = '$base.txt';
    for (var n = 2; files.any((file) => file.name == name); n++) {
      name = '$base $n.txt';
    }
    final file = UploadFile.text(name, text);
    if (file.bytes.length > maxUploadSize) return false;
    add(file);
    return true;
  }

  bool get ordinary => _client.ordinary;

  /// 现在能传。基础中继和旧版电脑不能。
  bool get supported => !ordinary && _client.supports((features) => features.attachments);

  // 断线时客户端仍记得上次协商的能力。
  bool get _connected => _client.transport != null && supported;

  /// 全部传完，可以随消息发出。
  bool get ready => files.isEmpty || _connected && files.every((file) => file.progress == null);

  void add(UploadFile file) {
    if (files.length >= maxUploads || file.bytes.isEmpty || file.bytes.length > maxUploadSize) return;
    files.add(file);
    notifyListeners();
    unawaited(resume());
  }

  void remove(UploadFile file) {
    if (!files.remove(file)) return;
    // 图片解码不能中止，等它释放位图再处理下一张。已发出的分段不用等回复。
    if (_running == file && (!file.image || file._prepared)) {
      _running = null;
      unawaited(resume());
    }
    notifyListeners();
  }

  void retry(UploadFile file) {
    file.failed = false;
    notifyListeners();
    unawaited(resume());
  }

  /// 选文件期间可能已经发出消息，收到确认只移除随它发出的附件。
  void clear([List<String>? sent]) {
    if (files.isEmpty) return;
    if (sent == null) {
      _running = null;
      files.clear();
    } else {
      files.removeWhere((file) => sent.contains(file.id));
    }
    notifyListeners();
  }

  /// 逐个传完，同一时间只处理一张大图。断线或降到基础中继时停下，连上后再调用。
  Future<void> resume() async {
    if (_running != null) return;
    while (_connected) {
      final file = files.where((file) => file.progress != null && !file.failed).firstOrNull;
      if (file == null) return;
      _running = file;
      try {
        if (!file._prepared && file.image) {
          final (:name, :bytes) = await shrinkPicture(file.name, file.bytes);
          if (_running != file) return;
          if (!files.contains(file)) {
            _running = null;
            continue;
          }
          file
            ..name = name
            ..bytes = bytes
            .._prepared = true;
        }
        await _upload(file);
      } on Disconnected {
        // 等待请求结束时可能已经重连，交给循环重新检查当前连接。
      } on Exception catch (error) {
        if (_running == file && supported) {
          debugPrint('上传 ${file.id} 失败: $error');
          file.failed = true;
          notifyListeners();
        }
      }
      // 移除时后面的文件已经接手，迟到的回复不能改它的状态。
      if (_running != file) return;
      _running = null;
    }
  }

  /// 从头问起，电脑回答已经收到多少，接着那里传。
  Future<void> _upload(UploadFile file) async {
    final UploadFile(:id, :name, :bytes) = file;
    var offset = 0;
    while (_running == file && _connected && offset < bytes.length) {
      final AttachmentUpload(:received, :attachment) = await _client.request<AttachmentUpload>(
        UploadAttachment(
          attachmentId: id,
          name: name,
          size: bytes.length,
          offset: offset,
          data: base64Encode(Uint8List.sublistView(bytes, offset, min(offset + _chunk, bytes.length))),
        ),
      );
      if (_running != file) return;
      final complete = received == bytes.length;
      if (received <= offset ||
          received > bytes.length ||
          (complete ? attachment?.id != id || attachment?.size != bytes.length : attachment != null)) {
        throw const FormatException('Invalid attachment upload response');
      }
      offset = received;
      file.progress = complete ? null : offset / bytes.length;
      notifyListeners();
    }
  }
}
