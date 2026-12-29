import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../state/computer.dart';

/// 一类可选的彩色图标，名称按界面语言取，`name` 存进用户数据。
typedef ObjectGroup = ({String label, List<({String name, String label})> items});

/// 电脑和项目的彩色图标，复制自 `../design/icons/objects/`。
abstract final class ObjectIcons {
  static const _root = 'assets/objects';

  static String asset(String name) => '$_root/$name.png';

  /// 按用途列出可选图标，项目另按类别分组。
  static Future<List<ObjectGroup>> groups(BuildContext context, {required bool computer}) {
    final language = Localizations.localeOf(context).languageCode == 'zh' ? 'zh' : 'en';
    List<({String name, String label})> items(Object? list) => [
      for (final item in (list! as List).cast<Map<String, Object?>>())
        (name: item['name']! as String, label: item[language]! as String),
    ];
    return DefaultAssetBundle.of(context)
        .loadStructuredData(
          '$_root/manifest.json',
          (text) => SynchronousFuture(jsonDecode(text) as Map<String, Object?>),
        )
        .then(
          (json) => [
            if (computer)
              (label: '', items: items(json['computers']))
            else
              for (final group in (json['projects']! as List).cast<Map<String, Object?>>())
                (label: group[language]! as String, items: items(group['items'])),
          ],
        );
  }
}

/// 一张彩色图标，不分电脑和项目。不认识的名字显示 [orElse]。
class ObjectImage extends StatelessWidget {
  const ObjectImage(this.name, {required this.size, super.key, this.frame, this.orElse});

  final String name;
  final double size;

  /// 图片外面的底，不认识的名字没有。
  final Widget Function(Widget image)? frame;
  final Widget? orElse;

  @override
  Widget build(BuildContext context) => Image.asset(
    ObjectIcons.asset(name),
    width: size,
    height: size,
    cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
    excludeFromSemantics: true,
    gaplessPlayback: true,
    frameBuilder: (_, image, _, _) => frame?.call(image) ?? image,
    errorBuilder: (_, _, _) => orElse ?? SizedBox.square(dimension: size),
  );
}

/// 列表和按钮里电脑或项目的图标：用户选的表情或彩色图标，没选过或不认识时是 [fallback]。
class PlaceIcon extends StatelessWidget {
  const PlaceIcon(this.icon, {required this.fallback, required this.size, super.key});

  /// 还没有电脑类型的数据，手机上看到的都是其他电脑，按服务器显示。
  PlaceIcon.computer(Computer computer, {required double size, Key? key})
    : this(computer.icon, fallback: 'server', size: size, key: key);

  final DisplayIcon? icon;
  final String fallback;
  final double size;

  /// 彩色图标居中放大，不改变占位。
  static const _scale = 1.16;

  Widget _object(String name, {Widget? orElse}) => ObjectImage(name, size: size * _scale, orElse: orElse);

  @override
  Widget build(BuildContext context) => switch (icon) {
    EmojiIcon(:final emoji) => SizedBox.square(
      dimension: size,
      child: FittedBox(
        child: Text(emoji, textScaler: TextScaler.noScaling, style: const TextStyle(height: 1)),
      ),
    ),
    final icon => SizedBox.square(
      dimension: size,
      child: OverflowBox(
        maxWidth: size * _scale,
        maxHeight: size * _scale,
        child: switch (icon) {
          BuiltinIcon(:final name) => _object(name, orElse: _object(fallback)),
          _ => _object(fallback),
        },
      ),
    ),
  };
}
