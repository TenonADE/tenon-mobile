import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as codec;
import 'package:tenon_mobile/state/picture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('头像压缩到 64 KB 以内，小图不放大，裁剪不出边', () async {
    final random = Random(1);
    final noise = codec.Image(width: 900, height: 500);
    for (final pixel in noise) {
      pixel.setRgb(random.nextInt(256), random.nextInt(256), random.nextInt(256));
    }
    final image = await openPicture(codec.encodePng(noise), longest: 2048);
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
}
