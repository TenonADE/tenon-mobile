import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'theme.dart';

/// 电脑或项目的图标：用户选的表情或内置图标，没选时是 [fallback]。
class PlaceIcon extends StatelessWidget {
  const PlaceIcon(this.icon, {required this.fallback, required this.size, super.key, this.color});

  final DisplayIcon? icon;
  final IconData fallback;
  final double size;
  final Color? color;

  /// 名称由桌面端写进协议，不认识的显示默认图标。
  static const _builtin = {
    'laptop': Icons.laptop_mac,
    'desktop': Icons.desktop_windows_outlined,
    'mini-pc': Icons.router_outlined,
    'server': Icons.dns_outlined,
    'code': Icons.code,
    'terminal': Icons.terminal,
    'globe': Icons.language,
    'book': Icons.menu_book,
    'phone': Icons.smartphone,
  };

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
        _builtin[name] ?? fallback,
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
