import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'theme.dart';

/// 电脑或项目的图标：用户选的表情或内置图标，没选时是 [fallback]。
class PlaceIcon extends StatelessWidget {
  const PlaceIcon(this.icon, {required this.fallback, required this.size, super.key, this.color});

  final DisplayIcon? icon;
  final IconData fallback;
  final double size;
  final Color? color;

  /// 项目可以选的内置图标，平时的和放在彩色底上的。名字存进用户数据，和 `../design/SPEC.md` 的表一致。
  static const choices = <String, (IconData, IconData)>{
    'code': (PhosphorIcons.code, PhosphorIcons.codeFill),
    'terminal': (PhosphorIcons.terminalWindow, PhosphorIcons.terminalWindowFill),
    'globe': (PhosphorIcons.globe, PhosphorIcons.globeFill),
    'phone': (PhosphorIcons.deviceMobile, PhosphorIcons.deviceMobileFill),
    'desktop': (PhosphorIcons.monitor, PhosphorIcons.monitorFill),
    'server': (PhosphorIcons.hardDrives, PhosphorIcons.hardDrivesFill),
    'database': (PhosphorIcons.database, PhosphorIcons.databaseFill),
    'cube': (PhosphorIcons.cube, PhosphorIcons.cubeFill),
    'cloud': (PhosphorIcons.cloud, PhosphorIcons.cloudFill),
    'chart': (PhosphorIcons.chartBar, PhosphorIcons.chartBarFill),
    'shield': (PhosphorIcons.shieldCheck, PhosphorIcons.shieldCheckFill),
    'wrench': (PhosphorIcons.wrench, PhosphorIcons.wrenchFill),
    'book': (PhosphorIcons.bookOpen, PhosphorIcons.bookOpenFill),
    'document': (PhosphorIcons.fileText, PhosphorIcons.fileTextFill),
    'palette': (PhosphorIcons.palette, PhosphorIcons.paletteFill),
    'camera': (PhosphorIcons.camera, PhosphorIcons.cameraFill),
    'music': (PhosphorIcons.musicNotes, PhosphorIcons.musicNotesFill),
    'game': (PhosphorIcons.gameController, PhosphorIcons.gameControllerFill),
    'shop': (PhosphorIcons.shoppingBag, PhosphorIcons.shoppingBagFill),
    'flask': (PhosphorIcons.flask, PhosphorIcons.flaskFill),
    'lightbulb': (PhosphorIcons.lightbulb, PhosphorIcons.lightbulbFill),
    'rocket': (PhosphorIcons.rocketLaunch, PhosphorIcons.rocketLaunchFill),
    'heart': (PhosphorIcons.heart, PhosphorIcons.heartFill),
    'house': (PhosphorIcons.house, PhosphorIcons.houseFill),
  };

  /// 只用于电脑，项目不再提供，以前选过的照常显示。
  static const _computers = {
    'laptop': (PhosphorIcons.laptop, PhosphorIcons.laptopFill),
    'mini-pc': (PhosphorIcons.computerTower, PhosphorIcons.computerTowerFill),
  };

  /// 不认识的名字返回 null，由调用方显示默认图标。
  static (IconData, IconData)? named(String name) => choices[name] ?? _computers[name];

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final plain = color ?? colors.textSecondary;
    return switch (icon) {
      EmojiIcon(:final emoji) => SizedBox.square(
        dimension: size,
        child: FittedBox(
          child: Text(emoji, textScaler: TextScaler.noScaling, style: const TextStyle(height: 1)),
        ),
      ),
      BuiltinIcon(:final name, color: final tint) => Icon(
        named(name)?.$1 ?? fallback,
        size: size,
        color: switch (tint) {
          'blue' => colors.running,
          'green' => colors.success,
          'orange' => colors.waiting,
          'red' => colors.error,
          _ => plain,
        },
      ),
      null => Icon(fallback, size: size, color: plain),
    };
  }
}
