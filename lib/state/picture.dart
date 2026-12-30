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
  final jpeg = head.startsWith('\xff\xd8\xff');
  final png = head.startsWith('\x89PNG\r\n\x1a\n');
  final known = jpeg || png || head.startsWith('GIF8') || head.startsWith('RIFF') && head.endsWith('WEBP');
  final stem = name.replaceFirst(RegExp(r'\.[^.]+$'), '');
  try {
    if (jpeg && !kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final data = await compute(_shrinkJpeg, bytes);
      return data == null ? original : (name: '$stem.jpg', bytes: data);
    }
    final image = await _decodePicture(bytes, known: known, png: png);
    if (image == null) return original;
    try {
      if (known && !jpeg) {
        // 尽量保留透明。
        final data = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
        if (data.length <= _agentLimit) return (name: '$stem.png', bytes: data);
      }
      var width = image.width;
      var height = image.height;
      while (true) {
        final opaque = await _onWhite(image, width, height);
        try {
          final data = await toJpeg(opaque);
          if (data.length <= _agentLimit) return (name: '$stem.jpg', bytes: data);
        } finally {
          opaque.dispose();
        }
        width = max(1, (width * 0.8).floor());
        height = max(1, (height * 0.8).floor());
      }
    } finally {
      image.dispose();
    }
  } on Exception {
    return original;
  }
}

/// 安卓 JPEG 全程在 CPU 处理，避免离屏绘制再读回时出现错块。
Uint8List? _shrinkJpeg(Uint8List bytes) {
  final info = codec.JpegDecoder().startDecode(bytes);
  if (info == null) return null;
  final longest = max(info.width, info.height);
  if (longest <= _agentLongest && bytes.length <= _agentLimit) return null;

  // 解码时直接采样并应用 EXIF 方向，避免先分配整张原图。
  final sample = [8, 4, 2, 1].firstWhere((n) => n == 1 || longest >= n * _agentLongest);
  final decoded = codec.JpegDecoder(scale: sample).decode(bytes);
  if (decoded == null) return null;
  final profile = decoded.iccProfile;
  decoded
    ..exif = codec.ExifData()
    ..iccProfile = null;
  var image = decoded;
  final scale = _agentLongest / max(image.width, image.height);
  if (scale < 1) {
    image = codec.copyResize(
      image,
      width: max(1, (image.width * scale).round()),
      height: max(1, (image.height * scale).round()),
      interpolation: codec.Interpolation.linear,
    );
  }
  // ICC 描述可以是 ASCII 或 UTF-16。Display P3 要先转成 sRGB 再去掉色彩配置。
  if (profile != null && String.fromCharCodes(profile.data).replaceAll('\x00', '').contains('Display P3')) {
    int channel(double value) => (clampDouble(value, 0, 1) * 255).round();
    for (final pixel in image) {
      final rgb = Color.from(
        alpha: 1,
        red: pixel.r / 255,
        green: pixel.g / 255,
        blue: pixel.b / 255,
        colorSpace: ui.ColorSpace.displayP3,
      ).withValues(colorSpace: ui.ColorSpace.extendedSRGB);
      pixel.setRgb(channel(rgb.r), channel(rgb.g), channel(rgb.b));
    }
  }
  while (true) {
    final data = codec.encodeJpg(image, quality: 82);
    if (data.length <= _agentLimit) return data;
    image = codec.copyResize(
      image,
      width: max(1, (image.width * 0.8).floor()),
      height: max(1, (image.height * 0.8).floor()),
      interpolation: codec.Interpolation.linear,
    );
  }
}

/// 交给系统解码并处理拍照方向。无需转换和动图都不取位图。
Future<ui.Image?> _decodePicture(Uint8List bytes, {required bool known, required bool png}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final scale = min(1.0, _agentLongest / max(descriptor.width, descriptor.height));
    if (known && scale == 1 && bytes.length <= _agentLimit) return null;
    // 有些平台只读 APNG 的第一帧。
    if (png && (codec.PngDecoder().startDecode(bytes)?.numFrames ?? 1) > 1) return null;
    final decoder = await descriptor.instantiateCodec(
      targetWidth: max(1, (descriptor.width * scale).round()),
      targetHeight: max(1, (descriptor.height * scale).round()),
    );
    try {
      if (decoder.frameCount > 1) return null;
      return (await decoder.getNextFrame()).image;
    } finally {
      decoder.dispose();
    }
  } finally {
    descriptor?.dispose();
    buffer.dispose();
  }
}

/// JPEG 没有透明，透明的地方填白。
Future<ui.Image> _onWhite(ui.Image image, int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawColor(const Color(0xffffffff), BlendMode.src)
    ..drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      Offset.zero & Size(width.toDouble(), height.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

/// 从图片里选的一块正方形：[center] 是中心，[zoom] 是 1 时边长等于图片的短边。
typedef Crop = ({Offset center, double zoom});

const maxZoom = 4.0;

Crop centerOf(ui.Image image) => (center: Offset(image.width / 2, image.height / 2), zoom: 1);

/// 只看像素是否透明。PNG 可能是普通照片，完全透明的图不能用作头像。
Future<bool> imageTransparency(ui.Image image) async {
  final data = (await image.toByteData())!;
  var visible = false, transparent = false;
  for (var i = 3; i < data.lengthInBytes; i += 4) {
    final alpha = data.getUint8(i);
    if (alpha > 0) visible = true;
    if (alpha < 255) transparent = true;
    if (visible && transparent) return true;
  }
  if (!visible) throw const FormatException('Empty avatar image');
  return false;
}

double _aspect(ui.Image image) => min(image.width, image.height) / max(image.width, image.height);
double minCropZoom(ui.Image image, {required bool transparent}) => transparent ? 0.5 * _aspect(image) : 1;

/// 新选的透明标志按长边留白。重开已保存的方图时沿用原构图。
Crop projectCrop(ui.Image image, {required bool transparent, bool saved = false}) =>
    transparent && !saved ? (center: centerOf(image).center, zoom: 0.74 * _aspect(image)) : centerOf(image);

double cropSide(ui.Image image, Crop crop) => min(image.width, image.height) / crop.zoom;

/// 允许在透明留白内平移，普通照片仍需铺满裁剪框。
Crop clampCrop(ui.Image image, Crop crop, {bool transparent = false}) {
  final zoomed = (
    center: crop.center,
    zoom: clampDouble(crop.zoom, minCropZoom(image, transparent: transparent), maxZoom),
  );
  final half = cropSide(image, zoomed) / 2;
  double fit(double x, int length) => clampDouble(x, min(half, length - half), max(half, length - half));
  return (center: Offset(fit(crop.center.dx, image.width), fit(crop.center.dy, image.height)), zoom: zoomed.zoom);
}

Rect cropRect(ui.Image image, Crop crop) =>
    Rect.fromCenter(center: crop.center, width: cropSide(image, crop), height: cropSide(image, crop));

/// 用整图作源矩形，让透明图片周围的留白也进入输出。
void drawAvatarCrop(Canvas canvas, ui.Image image, Crop crop, Size size) {
  final scale = size.height / cropSide(image, crop);
  final whole = Size(image.width.toDouble(), image.height.toDouble());
  canvas.drawImageRect(
    image,
    Offset.zero & whole,
    (size.center(Offset.zero) - crop.center * scale) & whole * scale,
    Paint()..filterQuality = FilterQuality.medium,
  );
}

/// 头像图片不超过这么大。
const avatarLimit = 64 * 1024;

/// 裁成正方形，边长不超过 256，不超过 [avatarLimit]。放得下时用 PNG，照片用 JPEG。
Future<({Uint8List bytes, int size})> encodeAvatar(ui.Image image, Crop crop, {bool preserveAlpha = false}) async {
  final rect = cropRect(image, crop);
  Future<ui.Image> draw(int size, {bool opaque = false}) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    // JPEG 没有透明，透明的地方填白。
    if (opaque) canvas.drawColor(const Color(0xffffffff), BlendMode.src);
    drawAvatarCrop(canvas, image, crop, Size.square(size.toDouble()));
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(size, size);
    } finally {
      picture.dispose();
    }
  }

  var size = clampDouble(rect.width, 1, 256).round();
  // PNG 超限时缩小透明标志，不能转成带白底的 JPEG。
  do {
    final plain = await draw(size);
    try {
      final png = (await plain.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      if (png.length <= avatarLimit) return (bytes: png, size: size);
    } finally {
      plain.dispose();
    }
    if (preserveAlpha) size = (size * 0.8).floor();
  } while (preserveAlpha);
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
