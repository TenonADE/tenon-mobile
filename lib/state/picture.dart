import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as codec;

/// 读出用户选的图片，长边不超过 [longest]。打不开时抛错。
Future<ui.Image> openPicture(Uint8List bytes, {required int longest}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final decoder = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final scale = min(1, longest / max(width, height));
      return ui.TargetImageSize(width: max(1, (width * scale).round()), height: max(1, (height * scale).round()));
    },
  );
  try {
    return (await decoder.getNextFrame()).image;
  } finally {
    decoder.dispose();
  }
}

/// 压成 JPEG，照片用它比 PNG 小得多。编码较慢，放到另一个 isolate。
Future<Uint8List> toJpeg(ui.Image image, {int quality = 82}) async {
  final pixels = (await image.toByteData())!;
  return compute(_encode, (pixels, image.width, image.height, quality));
}

Uint8List _encode((ByteData, int, int, int) input) {
  final (pixels, width, height, quality) = input;
  return codec.encodeJpg(
    codec.Image.fromBytes(width: width, height: height, bytes: pixels.buffer, numChannels: 4),
    quality: quality,
  );
}
