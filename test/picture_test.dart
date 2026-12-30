import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as codec;
import 'package:tenon_mobile/state/picture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('安卓相册 JPEG 按采样后的像素编码，应用方向并去掉元数据', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final photo = codec.Image(width: 4000, height: 256);
    photo.exif.imageIfd
      ..orientation = 6
      ..make = 'camera';
    photo.iccProfile = codec.IccProfile('test', codec.IccProfileCompression.none, Uint8List(128));
    for (final pixel in photo) {
      pixel.setRgb(pixel.x ~/ 64 * 4, pixel.y, pixel.x % 256);
    }
    final input = codec.encodeJpg(photo);
    final sent = await shrinkPicture('photo.jpeg', input);
    final decoded = codec.decodeJpg(sent.bytes)!;
    expect((sent.name, decoded.width, decoded.height), ('photo.jpg', 128, 2000));
    expect(decoded.exif.imageIfd.make, isNull);
    expect(decoded.exif.imageIfd.orientation, isNull);
    expect(decoded.iccProfile, isNull);
    final sampled = codec.JpegDecoder(scale: 2).decode(input)!;
    sampled.exif = codec.ExifData();
    sampled.iccProfile = null;
    expect(listEquals(sent.bytes, codec.encodeJpg(sampled, quality: 82)), isTrue);
    expect((await shrinkPicture(sent.name, sent.bytes)).bytes, same(sent.bytes));
  });

  test('安卓压缩 Display P3 时先转换颜色再去掉 ICC', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final photo = codec.Image(width: 2400, height: 48);
    codec.fill(photo, color: codec.ColorRgb8(220, 90, 70));
    final description = Uint8List.fromList([
      for (final c in 'Display P3'.codeUnits) ...[0, c],
    ]);
    photo.iccProfile = codec.IccProfile('test', codec.IccProfileCompression.none, description);
    final sent = await shrinkPicture('photo.jpg', codec.encodeJpg(photo));
    final decoded = codec.decodeJpg(sent.bytes)!;
    expect(decoded.iccProfile, isNull);
    final color = decoded.getPixel(20, 20);
    expect(color.r, closeTo(238, 4));
    expect(color.g, closeTo(78, 4));
    expect(color.b, closeTo(60, 4));
  });

  test('头像压缩到 64 KB 以内，小图不放大，裁剪不出边', () async {
    final random = Random(1);
    final noise = codec.Image(width: 900, height: 500);
    for (final pixel in noise) {
      pixel.setRgb(random.nextInt(256), random.nextInt(256), random.nextInt(256));
    }
    final image = await openPicture(codec.encodePng(noise), longest: 2048);
    expect(await imageTransparency(image), isFalse);
    final (:bytes, :size) = await encodeAvatar(image, centerOf(image));
    expect(bytes.length, lessThanOrEqualTo(avatarLimit));
    final sent = codec.decodeImage(bytes)!;
    expect((sent.width, sent.height), (size, size));
    final small = await openPicture(codec.encodePng(codec.Image(width: 80, height: 60)), longest: 2048);
    expect((await encodeAvatar(small, centerOf(small))).size, 60);
    final edge = clampCrop(image, (center: const Offset(-50, 9999), zoom: 9));
    expect(edge.zoom, maxZoom);
    expect(cropRect(image, edge).left, 0);
    expect(cropRect(image, edge).bottom, 500);
  });

  test('透明标志长边留白，重新编辑不缩小，裁剪成品保留 alpha', () async {
    final logo = codec.Image(width: 160, height: 80, numChannels: 4);
    codec.fill(logo, color: codec.ColorRgba8(20, 70, 180, 210));
    final image = await openPicture(codec.encodePng(logo), longest: 2048);
    addTearDown(image.dispose);
    expect(await imageTransparency(image), isTrue);
    final crop = projectCrop(image, transparent: true);
    expect(image.width / cropSide(image, crop), closeTo(0.74, 0.001));
    final edge = clampCrop(image, (center: const Offset(-2000, 2000), zoom: 0.1), transparent: true);
    expect(edge, (center: const Offset(0, 160), zoom: 0.25));
    final result = await encodeAvatar(image, crop, preserveAlpha: true);
    final decoded = codec.decodePng(result.bytes)!;
    expect(decoded.getPixel(0, 0).a, 0);
    expect(decoded.getPixel(decoded.width ~/ 2, decoded.height ~/ 2).a, closeTo(210, 1));
    final saved = await openPicture(result.bytes, longest: 256);
    addTearDown(saved.dispose);
    expect(projectCrop(saved, transparent: true, saved: true).zoom, 1);
  });

  test('透明 PNG 超过上限时缩小，完全透明的图片不能当头像', () async {
    final noise = codec.Image(width: 256, height: 256, numChannels: 4);
    final empty = await openPicture(codec.encodePng(noise), longest: 256);
    addTearDown(empty.dispose);
    await expectLater(imageTransparency(empty), throwsFormatException);
    final random = Random(23);
    for (final pixel in noise) {
      pixel.setRgba(random.nextInt(256), random.nextInt(256), random.nextInt(256), random.nextInt(256));
    }
    final image = await openPicture(codec.encodePng(noise), longest: 256);
    addTearDown(image.dispose);
    final result = await encodeAvatar(image, centerOf(image), preserveAlpha: true);
    expect(result.bytes.length, lessThanOrEqualTo(avatarLimit));
    expect(result.size, lessThan(256));
    final png = codec.decodePng(result.bytes)!;
    expect(png.hasAlpha, isTrue);
    expect(png.any((pixel) => pixel.a < 255), isTrue);
  });
}
