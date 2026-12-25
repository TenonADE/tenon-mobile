import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'vault.dart';

/// 深浅。
enum Mode { system, light, dark }

/// 字号档位，顺序同 `TypeTokens` 和 `SizeTokens` 里的列表。
enum TextStep { small, standard, large }

/// 这台手机上的外观，改动后立即写到磁盘。取值怎么变成颜色见 `ui/theme.dart`。
class Appearance extends ChangeNotifier {
  Appearance._(this._vault, Map<String, Object?> saved)
    : _mode = Mode.values.asNameMap()[saved['mode']] ?? Mode.system,
      _navy = saved['navy'] == true,
      _step = TextStep.values.asNameMap()[saved['step']] ?? TextStep.standard,
      _theme = saved['theme'] as String? ?? 'sky',
      _accent = switch (saved['accent']) {
        final int value => Color(value),
        _ => null,
      };

  static Future<Appearance> load(Vault vault) async => Appearance._(vault, await vault.appearance());

  final Vault _vault;
  Mode _mode;
  bool _navy;
  TextStep _step;
  String _theme;
  Color? _accent;

  Mode get mode => _mode;
  set mode(Mode value) => _save(() => _mode = value);

  /// 深色用深蓝底调，否则用石墨。
  bool get navy => _navy;
  set navy(bool value) => _save(() => _navy = value);

  TextStep get step => _step;
  set step(TextStep value) => _save(() => _step = value);

  /// 内置主题的名字，见 `builtinThemes`。换主题时强调色跟着换。
  String get theme => _theme;
  set theme(String value) => _save(() {
    _theme = value;
    _accent = null;
  });

  /// 自选的强调色，为 null 时跟随主题。
  Color? get accent => _accent;
  set accent(Color? value) => _save(() => _accent = value);

  void _save(VoidCallback change) {
    change();
    unawaited(
      _vault.saveAppearance({
        'mode': _mode.name,
        'navy': _navy,
        'step': _step.name,
        'theme': _theme,
        'accent': ?_accent?.toARGB32(),
      }),
    );
    notifyListeners();
  }
}
