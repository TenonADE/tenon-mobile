import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../ui/tokens.gen.dart';
import 'vault.dart';

enum Mode { system, light, dark }

enum Tone { soft, strong }

/// 字号档位，顺序同 `TypeTokens` 和 `SizeTokens` 里的列表。
enum TextStep { small, standard, large }

enum StepsStyle { icons, text }

enum ToolIconStyle {
  grayLine('gray-line'),
  graySolid('gray-solid'),
  colorDuotone('color-duotone'),
  colorSolid('color-solid'),
  colorHalo('color-halo');

  const ToolIconStyle(this.key);

  /// 持久化到磁盘的稳定键名，和桌面端保持一致。
  final String key;

  bool get colored => switch (this) {
    colorDuotone || colorSolid || colorHalo => true,
    grayLine || graySolid => false,
  };

  /// 解析已保存的值，兼容旧版 `gray` / `color`。
  static ToolIconStyle? parse(Object? value) {
    if (value is! String) return null;
    for (final style in values) {
      if (style.key == value || style.name == value) return style;
    }
    return switch (value) {
      'gray' => grayLine,
      'color' => colorDuotone,
      _ => null,
    };
  }
}

/// 这台手机上的外观，改动后立即写到磁盘。取值怎么变成颜色见 `ui/theme.dart`。
class Appearance extends ChangeNotifier {
  Appearance._(this._vault, Map<String, Object?> saved)
    : _mode = Mode.values.asNameMap()[saved['mode']] ?? Mode.system,
      _tone = Tone.values.asNameMap()[saved['tone']] ?? Tone.soft,
      _step = TextStep.values.asNameMap()[saved['step']] ?? TextStep.standard,
      _stepStyle = StepsStyle.values.asNameMap()[saved['stepStyle']] ?? StepsStyle.icons,
      _toolIcons = ToolIconStyle.parse(saved['toolIcons'] ?? saved['toolTone']) ?? ToolIconStyle.grayLine,
      _theme = switch (saved['theme']) {
        final String name when builtinThemes.containsKey(name) => name,
        _ => 'plain',
      },
      _accent = switch (saved['accent']) {
        final int value when value >= 0xff000000 && value <= 0xffffffff => Color(value),
        _ => null,
      },
      _replyCards = saved['replyCards'] != false,
      _relief = saved['relief'] == true;

  static Future<Appearance> load(Vault vault) async => Appearance._(vault, await vault.appearance());

  final Vault _vault;
  Mode _mode;
  Tone _tone;
  TextStep _step;
  StepsStyle _stepStyle;
  ToolIconStyle _toolIcons;
  String _theme;
  Color? _accent;
  bool _replyCards;
  bool _relief;

  Mode get mode => _mode;
  set mode(Mode value) => _save(() => _mode = value);

  Tone get tone => _tone;
  set tone(Tone value) => _save(() => _tone = value);

  TextStep get step => _step;
  set step(TextStep value) => _save(() => _step = value);

  StepsStyle get stepStyle => _stepStyle;
  set stepStyle(StepsStyle value) => _save(() => _stepStyle = value);

  ToolIconStyle get toolIcons => _toolIcons;
  set toolIcons(ToolIconStyle value) => _save(() => _toolIcons = value);

  String get theme => _theme;
  set theme(String value) => _save(() {
    _theme = value;
    _accent = null;
  });

  /// 自选的强调色，为 null 时跟随主题。
  Color? get accent => _accent;
  set accent(Color? value) => _save(() => _accent = value);

  bool get replyCards => _replyCards;
  set replyCards(bool value) => _save(() => _replyCards = value);

  bool get relief => _relief;
  set relief(bool value) => _save(() => _relief = value);

  void _save(VoidCallback change) {
    change();
    unawaited(
      _vault.saveAppearance({
        'mode': _mode.name,
        'tone': _tone.name,
        'step': _step.name,
        'stepStyle': _stepStyle.name,
        'toolIcons': _toolIcons.key,
        'theme': _theme,
        'accent': ?_accent?.toARGB32(),
        'replyCards': _replyCards,
        'relief': _relief,
      }),
    );
    notifyListeners();
  }
}
