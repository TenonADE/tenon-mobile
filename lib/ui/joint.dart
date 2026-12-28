import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'harness_mark.dart';

/// 压印平铺时一块的边长。
const jointSize = 560.0;

(String, double)? _key;
late Future<ui.Image> _tile;

/// 把压印素材画成一块可平铺的图，每个像素对应屏幕上的一个像素。只留最近用的一张。
Future<ui.Image> jointTile(String asset, double pixelRatio) {
  if (_key != (asset, pixelRatio)) {
    final key = _key = (asset, pixelRatio);
    _tile = _draw(asset, (jointSize * pixelRatio).round()).then((image) {
      // 之后直接拿到，换一处显示时不会先闪一帧没有压印的。
      if (_key == key) _tile = SynchronousFuture(image);
      return image;
    });
  }
  return _tile;
}

Future<ui.Image> _draw(String asset, int pixels) async {
  final svg = await rootBundle.loadString(asset);
  final recorder = ui.PictureRecorder();
  final opacity = double.parse(_opacity.firstMatch(svg)?[1] ?? '1');
  final canvas = Canvas(recorder)
    ..scale(pixels / double.parse(_width.firstMatch(svg)![1]!))
    ..saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
  for (final path in _path.allMatches(svg)) {
    final [data!, x!, y!, angle!, fill!, stroke] = path.groups(const [1, 2, 3, 4, 5, 6]);
    canvas
      ..save()
      ..translate(double.parse(x), double.parse(y))
      ..rotate(double.parse(angle) * _degree)
      ..drawPath(
        evenOddPath(data),
        Paint()
          ..color = _color(stroke ?? fill)
          ..style = stroke == null ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = 1,
      )
      ..restore();
  }
  canvas.restore();
  final picture = recorder.endRecording();
  final image = picture.toImageSync(pixels, pixels);
  picture.dispose();
  return image;
}

const _degree = 3.1415926535897932 / 180;

// 只认 ../design/wall/ 里的写法。
final _opacity = RegExp(r'<svg opacity="([\d.]+)"');
final _width = RegExp(r' width="(\d+)"');
final _path = RegExp(
  r'<path d="([^"]+)" transform="translate\((\S+) (\S+)\) rotate\((\S+)\)" fill="([^"]+)"(?: stroke="([^"]+)")?',
);

Color _color(String rgba) {
  final [r, g, b, a] = rgba.substring(5, rgba.length - 1).split(',').map(double.parse).toList();
  return Color.fromRGBO(r.round(), g.round(), b.round(), a);
}
