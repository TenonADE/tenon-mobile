import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/appearance.dart';
import 'theme.dart';

/// 主题文件，格式和桌面端相同，见 `../desktop/README.md` 的“外观和主题文件”。

const _version = 1;

/// 不应超过 256 KB。
const themeFileLimit = 256 * 1024;

/// 桌面端还能改圆角和字体，手机上不用，只检查写法。
final _unused = {
  for (final size in ['sm', 'md', 'lg', 'xl']) 'radius.$size': RegExp(r'^\d{1,2}px$'),
  for (final font in ['sans', 'mono']) 'font.$font': RegExp(r'''^[\p{L}\d ,'"_-]{1,300}$''', unicode: true),
};

/// 解析并校验。不认识的 token 跳过，列在 `ignored` 里。不合规时抛出 [FormatException]，说明是给用户看的。
({ThemeFile file, List<String> ignored}) parseTheme(List<int> bytes, Strings strings) {
  if (bytes.length > themeFileLimit) throw FormatException(strings.themeTooLarge);
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw FormatException(strings.themeNotJson);
  }
  final data = json is Map<String, Object?> ? json : const <String, Object?>{};
  if (data['tenonTheme'] != _version) throw FormatException(strings.themeWrongVersion(_version));
  final name = switch (data['name']) {
    final String name => name.trim(),
    _ => '',
  };
  if (name.isEmpty || name.length > 40) throw FormatException(strings.themeBadName);
  final ignored = <String>{};
  Map<String, Color>? read(String mode) {
    if (!data.containsKey(mode)) return null;
    final source = data[mode];
    if (source is! Map<String, Object?>) throw FormatException(strings.themeBadValue(mode));
    final colors = <String, Color>{};
    for (final MapEntry(key: token, :value) in source.entries) {
      final Object? valid;
      if (TenonColors.themeable.contains(token)) {
        valid = colors[token] = _color(value) ?? (throw FormatException(strings.themeBadValue('$mode · $token')));
      } else if (_unused[token] case final pattern?) {
        valid = value is String && pattern.hasMatch(value) ? value : null;
      } else {
        ignored.add(token);
        continue;
      }
      if (valid == null) throw FormatException(strings.themeBadValue('$mode · $token'));
    }
    return colors;
  }

  final ThemeFile file = (name: name, light: read('light'), dark: read('dark'));
  if (file.light == null && file.dark == null) throw FormatException(strings.themeEmpty);
  return (file: file, ignored: [...ignored]);
}

/// 把当前的外观写成主题文件，只有一套的主题只写那一套。不含背景图片。
Uint8List exportTheme(Appearance appearance, String name) {
  Map<String, String>? write(Brightness mode, Mode other) {
    if (appearance.fixed == other) return null;
    final colors = TenonColors.of(appearance, mode);
    return {for (final token in TenonColors.themeable) token: hex(colors[token])};
  }

  return utf8.encode(
    '${const JsonEncoder.withIndent('  ').convert({'tenonTheme': _version, 'name': name, 'light': ?write(Brightness.light, Mode.dark), 'dark': ?write(Brightness.dark, Mode.light)})}\n',
  );
}

/// `#rrggbb`，半透明的是 `#rrggbbaa`。
String hex(Color color) {
  final argb = color.toARGB32().toRadixString(16).padLeft(8, '0');
  return '#${argb.substring(2)}${argb.startsWith('ff') ? '' : argb.substring(0, 2)}';
}

Color? _color(Object? value) {
  if (value is! String || !RegExp(r'^#([\da-f]{3,4}|[\da-f]{6}|[\da-f]{8})$', caseSensitive: false).hasMatch(value)) {
    return null;
  }
  var digits = value.substring(1);
  if (digits.length < 6) digits = [for (final digit in digits.split('')) digit * 2].join();
  final alpha = digits.length == 8 ? digits.substring(6) : 'ff';
  return Color(int.parse('$alpha${digits.substring(0, 6)}', radix: 16));
}
