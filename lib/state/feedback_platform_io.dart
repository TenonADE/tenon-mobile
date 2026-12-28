import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

/// 当前设备对应的反馈平台枚举。
FeedbackPlatform currentFeedbackPlatform() {
  if (Platform.isIOS) return FeedbackPlatform.ios;
  if (Platform.isAndroid) return FeedbackPlatform.android;
  if (Platform.isMacOS) return FeedbackPlatform.macos;
  if (Platform.isWindows) return FeedbackPlatform.windows;
  return FeedbackPlatform.linux;
}

/// 当前设备的操作系统版本说明。
String currentOsVersion() {
  final raw = '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'.trim().replaceAll(RegExp(r'\s+'), ' ');
  return raw.isEmpty ? Platform.operatingSystem : raw;
}

/// 在后台 isolate 流式解压 gzip 日志并只保留最后一段，避免大日志解压阻塞界面或占满内存。
Future<({String text, bool trimmed})> previewGzipLog(
  Uint8List gzBytes, {
  int maxBytes = 16 * 1024,
  int maxLines = 80,
}) => compute(_decodeLogTail, (gzBytes, maxBytes, maxLines));

({String text, bool trimmed}) _decodeLogTail((Uint8List, int, int) input) {
  final (gzBytes, maxBytes, maxLines) = input;
  final collector = _TailByteSink(maxBytes);
  final decoder = gzip.decoder.startChunkedConversion(collector);
  const step = 16 * 1024;
  for (var offset = 0; offset < gzBytes.length; offset += step) {
    final end = offset + step < gzBytes.length ? offset + step : gzBytes.length;
    decoder.add(Uint8List.sublistView(gzBytes, offset, end));
  }
  decoder.close();

  var text = utf8.decode(collector.bytes, allowMalformed: true);
  var trimmed = collector.trimmed;
  // 前面被裁掉时，首行可能截在半句或半个多字节字符中间，直接跳过这一行。
  if (trimmed) {
    final newline = text.indexOf('\n');
    if (newline != -1 && newline + 1 < text.length) {
      text = text.substring(newline + 1);
    }
  }
  final lines = text.split('\n');
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  if (lines.length > maxLines) {
    trimmed = true;
    text = lines.sublist(lines.length - maxLines).join('\n');
  } else {
    text = lines.join('\n');
  }
  return (text: text, trimmed: trimmed);
}

/// 只保留末尾 [limit] 字节的滑动窗口，防止高压缩比日志解压撑爆内存。
class _TailByteSink implements Sink<List<int>> {
  _TailByteSink(this.limit);

  final int limit;
  final _buffer = <int>[];
  bool trimmed = false;

  Uint8List get bytes => Uint8List.fromList(_buffer);

  @override
  void add(List<int> data) {
    if (data.isEmpty) return;
    if (data.length >= limit) {
      trimmed = true;
      _buffer
        ..clear()
        ..addAll(data.sublist(data.length - limit));
      return;
    }
    _buffer.addAll(data);
    if (_buffer.length > limit * 2) {
      trimmed = true;
      _buffer.removeRange(0, _buffer.length - limit);
    }
  }

  @override
  void close() {
    if (_buffer.length > limit) {
      trimmed = true;
      _buffer.removeRange(0, _buffer.length - limit);
    }
  }
}
