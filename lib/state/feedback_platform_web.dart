import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

/// 网页开发验证版回退到当前模拟的目标平台。
FeedbackPlatform currentFeedbackPlatform() => switch (defaultTargetPlatform) {
  TargetPlatform.iOS => FeedbackPlatform.ios,
  TargetPlatform.android => FeedbackPlatform.android,
  TargetPlatform.macOS => FeedbackPlatform.macos,
  TargetPlatform.windows => FeedbackPlatform.windows,
  TargetPlatform.linux || TargetPlatform.fuchsia => FeedbackPlatform.linux,
};

String currentOsVersion() => 'web (${defaultTargetPlatform.name})';

/// 网页版只用于开发验证，不依赖 dart:io 的 gzip 解压。
Future<({String text, bool trimmed})> previewGzipLog(
  Uint8List gzBytes, {
  int maxBytes = 16 * 1024,
  int maxLines = 80,
}) async => throw UnsupportedError('Log preview is not supported on web');
