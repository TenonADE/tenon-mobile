import 'dart:convert';
import 'dart:math';

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 头像的状态，[layers] 是要叠放的图层，从下到上。
enum AvatarMood {
  idle(['body', 'idle']),
  working(['body', 'working-eyes', 'working-pupils']),
  needs(['body', 'needs']),
  error(['body', 'error']);

  const AvatarMood(this.layers);

  final List<String> layers;
}

/// 一个内置形象。位置和行程都是边长的比例。
class AvatarFigure {
  AvatarFigure._(Map<String, Object?> json)
    : name = json['name']! as String,
      category = json['category']! as String,
      background = json['background']! as String,
      eyes = _offset((json['eyes']! as Map)['center']),
      scan = _numbers((json['pupilRange']! as Map)['x']).first,
      jumpScale = (json['jumpScale']! as num).toDouble(),
      pivot = _offset(json['pivot']);

  final String name;
  final String category;

  /// 没选底色时用的底色名。
  final String background;
  final Offset eyes;

  /// 瞳孔向左移到头的位移，是负数。
  final double scan;
  final double jumpScale;
  final Offset pivot;

  String asset(String layer) => '${AvatarSet._root}/$category/$name/$layer.webp';
}

/// 全部内置形象、底色和动作，来自 `../design/domo/manifest.json`，格式见 `../design/README.md`。
class AvatarSet {
  AvatarSet._(Map<String, Object?> json)
    : scale = (json['scale']! as num).toDouble(),
      layers = [...(json['layers']! as List).cast<String>()],
      figures = [for (final item in json['items']! as List) AvatarFigure._(item as Map<String, Object?>)],
      _backgrounds = (json['backgrounds']! as Map<String, Object?>).cast<String, Map<String, Object?>>(),
      _motion = json['motion']! as Map<String, Object?>;

  static const _root = 'assets/domo';

  /// 只解析一次，之后同步返回。
  static Future<AvatarSet> load(AssetBundle bundle) => bundle.loadStructuredData(
    '$_root/manifest.json',
    (text) => SynchronousFuture(AvatarSet._(jsonDecode(text) as Map<String, Object?>)),
  );

  /// 形象的边长占头像的比例，四周留出底色。
  final double scale;
  final List<String> layers;
  final List<AvatarFigure> figures;
  Iterable<String> get colors => _backgrounds.keys;
  final Map<String, Map<String, Object?>> _backgrounds;
  final Map<String, Object?> _motion;

  late final _curve = switch (_numbers(_motion['curve'])) {
    [final a, final b, final c, final d] => Cubic(a, b, c, d),
    _ => throw const FormatException('curve'),
  };
  late final _frames = <(String, String?), List<List<double>>>{};

  /// 没设或不认识的名字用第一个形象。
  AvatarFigure figure(String? name) => figures.firstWhere((figure) => figure.name == name, orElse: () => figures.first);

  /// 没设或不认识的底色用 [figure] 默认的。
  Color background(AvatarFigure figure, String? color, Brightness brightness) {
    final value = (_backgrounds[color] ?? _backgrounds[figure.background]!)[brightness.name]! as String;
    return Color(0xff000000 | int.parse(value.substring(1), radix: 16));
  }

  /// 动作一遍的时长，闲置不动，为 null。
  Duration? duration(AvatarMood mood) => switch (mood) {
    AvatarMood.idle => null,
    AvatarMood.working => _duration('workMs'),
    AvatarMood.needs => _duration('needsMs'),
    AvatarMood.error => _duration('errorMs'),
  };

  Duration _duration(String key) => Duration(milliseconds: _motion[key]! as int);

  /// 动作进行到 [progress]（0 到 1）时 [mood] 各图层的变换，顺序同 [AvatarMood.layers]。[size] 是边长。
  ///
  /// 眼睛随身体一起动，瞳孔的左右移动和眨眼叠加在上面。
  List<Matrix4> pose(AvatarFigure figure, AvatarMood mood, double progress, double size) {
    final body = switch (mood) {
      AvatarMood.idle => Matrix4.identity(),
      AvatarMood.working => _body(figure, _at('work', progress, figure.category), size),
      AvatarMood.needs => _body(figure, _at('needs', progress, figure.category), size, jump: figure.jumpScale),
      AvatarMood.error => _body(figure, _at('shake', progress), size),
    };
    return [
      for (final layer in mood.layers)
        switch (layer) {
          'working-pupils' =>
            body.clone()..translateByDouble(_at('scan', progress).single * figure.scan * size, 0, 0, 1),
          'needs' => body.multiplied(
            _around(figure.eyes * size, (at) => at.scaleByDouble(1, _at('blink', progress).single, 1, 1)),
          ),
          _ => body,
        },
    ];
  }

  static Matrix4 _body(AvatarFigure figure, List<double> frame, double size, {double jump = 1}) {
    final [y, degrees, scaleX, scaleY] = frame;
    return Matrix4.translationValues(0, (y < 0 ? y * jump : y) * size, 0)..multiply(
      _around(figure.pivot * size, (at) {
        at
          ..rotateZ(degrees * pi / 180)
          ..scaleByDouble(scaleX, scaleY, 1, 1);
      }),
    );
  }

  /// 以 [center] 为中心变换。
  static Matrix4 _around(Offset center, void Function(Matrix4 at) transform) {
    final at = Matrix4.translationValues(center.dx, center.dy, 0);
    transform(at);
    return at..translateByDouble(-center.dx, -center.dy, 0, 1);
  }

  /// [name] 动作在 [progress] 时的各项数值，相邻两项之间按曲线插值。身体的动作按形象的类别 [category] 分开。
  List<double> _at(String name, double progress, [String? category]) {
    final frames = _frames[(name, category)] ??= [
      for (final frame in (category == null ? _motion : _motion[category]! as Map)[name]! as List) _numbers(frame),
    ];
    final next = frames.indexWhere((frame) => frame.first > progress);
    if (next < 0) return frames.last.sublist(1);
    final [start, ...from] = frames[next - 1];
    final [end, ...to] = frames[next];
    final t = _curve.transform((progress - start) / (end - start));
    return [for (final (index, value) in from.indexed) value + (to[index] - value) * t];
  }
}

List<double> _numbers(Object? json) => [for (final value in json! as List) (value as num).toDouble()];

Offset _offset(Object? json) => switch (_numbers(json)) {
  [final x, final y] => Offset(x, y),
  _ => throw const FormatException('坐标'),
};
