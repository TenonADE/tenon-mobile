import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../state/computer.dart';
import 'theme.dart';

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

  // 浅色细线在白底压暗，深色主题里的单色黑图标反相。只调整图案，保留透明度和圆底。
  Widget _contrast(Widget image, double k, {double offset = 0}) => ColorFiltered(
    colorFilter: ColorFilter.matrix(<double>[
      k, 0, 0, 0, offset, // R
      0, k, 0, 0, offset, // G
      0, 0, k, 0, offset, // B
      0, 0, 0, 1, 0, // A
    ]),
    child: image,
  );

  @override
  Widget build(BuildContext context) => Image.asset(
    ObjectIcons.asset(name),
    width: size,
    height: size,
    cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
    excludeFromSemantics: true,
    gaplessPlayback: true,
    frameBuilder: (context, image, _, _) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      final adjusted = switch (name) {
        'stack-react' || 'stack-reactnative' when !dark => _contrast(image, 0.66),
        'stack-electron' => _contrast(image, dark ? 2.05 : 0.76),
        'stack-astro' when dark => _contrast(image, 1.1, offset: 140),
        'stack-dotnetcore' when dark => _contrast(image, 1.75),
        'stack-rust' || 'stack-nextjs' || 'stack-expo' when dark => _contrast(image, -0.94, offset: 240),
        _ => image,
      };
      return frame?.call(adjusted) ?? adjusted;
    },
    errorBuilder: (_, _, _) => orElse ?? SizedBox.square(dimension: size),
  );
}

/// 列表和按钮里电脑或项目的图标：用户选的表情或彩色图标，没选过或不认识时是 [fallback]。
class PlaceIcon extends StatelessWidget {
  const PlaceIcon(this.icon, {required this.fallback, required this.size, super.key, this.glyph}) : _computer = false;

  /// 还没有电脑类型的数据，手机上看到的都是其他电脑，按服务器显示。
  PlaceIcon.computer(Computer computer, {required this.size, super.key, this.glyph})
    : icon = computer.icon,
      fallback = 'server',
      _computer = true;

  final DisplayIcon? icon;
  final String fallback;

  /// 占位的边长，只管对齐。
  final double size;

  /// 画出来的边长，在占位里居中，可以超出。不传时按项目或电脑取当前档位的大小。
  final double? glyph;
  final bool _computer;

  @override
  Widget build(BuildContext context) {
    final glyph = this.glyph ?? (_computer ? context.sizes.glyphComputer : context.sizes.glyph);
    return SizedBox.square(
      dimension: size,
      child: OverflowBox(
        minWidth: 0,
        minHeight: 0,
        maxWidth: glyph,
        maxHeight: glyph,
        child: switch (icon) {
          EmojiIcon(:final emoji) => SizedBox.square(
            dimension: glyph,
            child: FittedBox(
              child: Text(emoji, textScaler: TextScaler.noScaling, style: const TextStyle(height: 1)),
            ),
          ),
          BuiltinIcon(:final name) => ObjectImage(
            name,
            size: glyph,
            orElse: ObjectImage(fallback, size: glyph),
          ),
          _ => ObjectImage(fallback, size: glyph),
        },
      ),
    );
  }
}
