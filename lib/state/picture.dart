import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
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

/// 发给 Agent 的图片长边不超过 2000，不超过 3.75 MB，更大的不会作为图片交给模型。
const _agentLongest = 2000;
const _agentLimit = 3840 * 1024;

/// 太大的或模型不认的格式（例如 HEIC）改成模型能看的，其余原样返回。动图不改，打不开的也不改。
Future<({String name, Uint8List bytes})> shrinkPicture(String name, Uint8List bytes) async {
  final original = (name: name, bytes: bytes);
  final head = String.fromCharCodes(bytes.take(12));
  if (head.startsWith('GIF8')) return original;
  final jpeg = head.startsWith('\xff\xd8\xff');
  final known = jpeg || head.startsWith('\x89PNG') || head.startsWith('RIFF') && head.endsWith('WEBP');
  final stem = name.replaceFirst(RegExp(r'\.[^.]+$'), '');
  try {
    if (known && bytes.length <= _agentLimit) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      final longest = max(descriptor.width, descriptor.height);
      descriptor.dispose();
      buffer.dispose();
      if (longest <= _agentLongest) return original;
    }
    final image = await openPicture(bytes, longest: _agentLongest);
    try {
      if (known && !jpeg) {
        // 尽量保留透明。
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
        if (png.length <= _agentLimit) return (name: '$stem.png', bytes: png);
      }
      final opaque = await _onWhite(image);
      try {
        return (name: '$stem.jpg', bytes: await toJpeg(opaque));
      } finally {
        opaque.dispose();
      }
    } finally {
      image.dispose();
    }
  } on Exception {
    return original;
  }
}

/// JPEG 没有透明，透明的地方填白。
Future<ui.Image> _onWhite(ui.Image image) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawColor(const Color(0xffffffff), BlendMode.src)
    ..drawImage(image, Offset.zero, Paint());
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(image.width, image.height);
  } finally {
    picture.dispose();
  }
}

/// 从图片里选的一块正方形：[center] 是中心，[zoom] 是 1 时边长等于图片的短边。
typedef Crop = ({Offset center, double zoom});

const maxZoom = 4.0;

Crop centerOf(ui.Image image) => (center: Offset(image.width / 2, image.height / 2), zoom: 1);

double cropSide(ui.Image image, Crop crop) => min(image.width, image.height) / crop.zoom;

/// 选的范围，越出图片时移回来。
Crop clampCrop(ui.Image image, Crop crop) {
  final zoomed = (center: crop.center, zoom: clampDouble(crop.zoom, 1, maxZoom));
  final half = cropSide(image, zoomed) / 2;
  return (
    center: Offset(
      clampDouble(crop.center.dx, half, image.width - half),
      clampDouble(crop.center.dy, half, image.height - half),
    ),
    zoom: zoomed.zoom,
  );
}

Rect cropRect(ui.Image image, Crop crop) =>
    Rect.fromCenter(center: crop.center, width: cropSide(image, crop), height: cropSide(image, crop));

/// 头像图片不超过这么大。
const avatarLimit = 64 * 1024;

/// 裁成正方形，边长不超过 256，不超过 [avatarLimit]。放得下时用 PNG，照片用 JPEG。
Future<({Uint8List bytes, int size})> encodeAvatar(ui.Image image, Crop crop) async {
  final rect = cropRect(image, crop);
  Future<ui.Image> draw(int size, {bool opaque = false}) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    // JPEG 没有透明，透明的地方填白。
    if (opaque) canvas.drawColor(const Color(0xffffffff), BlendMode.src);
    canvas.drawImageRect(
      image,
      rect,
      Offset.zero & Size.square(size.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(size, size);
    } finally {
      picture.dispose();
    }
  }

  var size = clampDouble(rect.width, 1, 256).round();
  final plain = await draw(size);
  final png = (await plain.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  plain.dispose();
  if (png.length <= avatarLimit) return (bytes: png, size: size);
  while (true) {
    final opaque = await draw(size, opaque: true);
    try {
      for (final quality in [90, 80, 70, 60]) {
        final jpeg = await toJpeg(opaque, quality: quality);
        if (jpeg.length <= avatarLimit) return (bytes: jpeg, size: size);
      }
    } finally {
      opaque.dispose();
    }
    size = (size * 0.8).floor();
  }
}
