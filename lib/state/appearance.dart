import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'local_file.dart';
import 'vault.dart';

/// 深浅。
enum Mode { system, light, dark }

/// 浓淡。
enum Tone { soft, strong }

/// 字号档位，顺序同 `TypeTokens` 和 `SizeTokens` 里的列表。
enum TextStep { small, standard, large }

/// 工具图标的颜色。
enum ToolTone { color, gray }

/// 任务页的背景：主题的渐变、纯色或用户的图片。
enum Backdrop { theme, plain, image }

/// 导入的主题里一种浓淡的颜色。
typedef ThemeModes = ({Map<String, Color>? light, Map<String, Color>? dark});

/// 导入的主题，只含颜色的取值。只写了一套时固定成那一种深浅。[strong] 只含浓和淡不同的值，没有时固定用淡。
/// 校验见 `ui/theme_file.dart`。
typedef ThemeFile = ({String name, Map<String, Color>? light, Map<String, Color>? dark, ThemeModes? strong});

/// 这台手机上的外观，改动后立即写到磁盘。取值怎么变成颜色见 `ui/theme.dart`。
class Appearance extends ChangeNotifier {
  Appearance._(this._vault, Map<String, Object?> saved, this._image)
    : _mode = Mode.values.asNameMap()[saved['mode']] ?? Mode.system,
      // 旧版存的是深色底调：深蓝转成浓，石墨转成淡。
      _tone = Tone.values.asNameMap()[saved['tone']] ?? (saved['navy'] == true ? Tone.strong : Tone.soft),
      _step = TextStep.values.asNameMap()[saved['step']] ?? TextStep.standard,
      _toolTone = ToolTone.values.asNameMap()[saved['toolTone']] ?? ToolTone.color,
      _theme = saved['theme'] as String? ?? 'sky',
      _imported = switch (saved['imported']) {
        {'name': final String name, 'light': final Object? light, 'dark': final Object? dark} && final Map file => (
          name: name,
          light: _colors(light),
          dark: _colors(dark),
          strong: switch (file['strong']) {
            {'light': final Object? light, 'dark': final Object? dark} => (light: _colors(light), dark: _colors(dark)),
            _ => null,
          },
        ),
        _ => null,
      },
      _accent = switch (saved['accent']) {
        final int value => Color(value),
        _ => null,
      },
      _relief = saved['relief'] != false,
      _veil = saved['veil'] as int? ?? 25 {
    final backdrop = Backdrop.values.asNameMap()[saved['backdrop']] ?? Backdrop.theme;
    _backdrop = backdrop == Backdrop.image && _image == null ? Backdrop.theme : backdrop;
  }

  static Future<Appearance> load(Vault vault) async {
    final saved = await vault.appearance();
    final image = saved['backdrop'] == Backdrop.image.name ? await readLocal(_file) : null;
    return Appearance._(vault, saved, image);
  }

  /// [theme] 是它时用导入的主题。
  static const own = 'own';
  static const maxVeil = 80;
  static const _file = 'background.jpg';

  final Vault _vault;
  Mode _mode;
  Tone _tone;
  TextStep _step;
  ToolTone _toolTone;
  String _theme;
  ThemeFile? _imported;
  Color? _accent;
  late Backdrop _backdrop;
  bool _relief;
  Uint8List? _image;
  int _veil;

  /// 用户选的深浅，实际显示的见 [shownMode]。
  Mode get mode => _mode;
  set mode(Mode value) => _save(() => _mode = value);

  /// 主题只有一套颜色时固定成那一种。
  Mode get shownMode => fixed ?? _mode;

  Mode? get fixed => fixedOf(theme);

  /// 主题 [name] 固定的深浅，两种都有时为 null。
  Mode? fixedOf(String name) => switch (name == own ? _imported : null) {
    final file? when file.light == null => Mode.dark,
    final file? when file.dark == null => Mode.light,
    _ => null,
  };

  /// 用户选的浓淡，实际显示的见 [toneOf]。
  Tone get tone => _tone;
  set tone(Tone value) => _save(() => _tone = value);

  /// 导入的主题没有浓的一档。
  bool get softOnly => theme == own && _imported?.strong == null;

  /// 主题 [name] 显示哪一档。
  Tone toneOf(String name) => name == own && _imported?.strong == null ? Tone.soft : _tone;

  TextStep get step => _step;
  set step(TextStep value) => _save(() => _step = value);

  ToolTone get toolTone => _toolTone;
  set toolTone(ToolTone value) => _save(() => _toolTone = value);

  /// 内置主题的名字，见 `builtinThemes`，或 [own]。换主题时强调色和背景跟着换。
  String get theme => _theme;
  set theme(String value) => _save(() {
    _theme = value;
    _accent = null;
    _dropImage(Backdrop.theme);
  });

  /// 最近导入的主题，再导入时替换。
  ThemeFile? get imported => _imported;

  /// 导入后立即启用。
  void import(ThemeFile file) {
    _imported = file;
    theme = own;
  }

  /// 自选的强调色，为 null 时跟随主题。
  Color? get accent => _accent;
  set accent(Color? value) => _save(() => _accent = value);

  /// 换成图片用 [useImage]。
  Backdrop get backdrop => _backdrop;
  set backdrop(Backdrop value) => _save(() => _dropImage(value));

  bool get relief => _relief;
  set relief(bool value) => _save(() => _relief = value);

  /// 背景图片，只存在这台手机上。
  Uint8List? get image => _image;

  Future<void> useImage(Uint8List jpeg) async {
    await writeLocal(_file, jpeg);
    _save(() {
      _image = jpeg;
      _backdrop = Backdrop.image;
    });
  }

  /// 背景图片淡化多少，0 到 [maxVeil]。
  int get veil => _veil;
  set veil(int value) => _save(() => _veil = value);

  /// 拖动滑杆时先显示，松手后再写到磁盘。
  void previewVeil(int value) {
    _veil = value;
    notifyListeners();
  }

  /// 不再用的图片不留着。
  void _dropImage(Backdrop next) {
    if (_image != null) unawaited(deleteLocal(_file));
    _image = null;
    _backdrop = next;
  }

  static Map<String, Color>? _colors(Object? saved) => switch (saved) {
    final Map<String, Object?> values => {
      for (final MapEntry(:key, :value) in values.entries) key: Color(value! as int),
    },
    _ => null,
  };

  static Map<String, int>? _numbers(Map<String, Color>? colors) =>
      colors?.map((token, color) => MapEntry(token, color.toARGB32()));

  void _save(VoidCallback change) {
    change();
    unawaited(
      _vault.saveAppearance({
        'mode': _mode.name,
        'tone': _tone.name,
        'step': _step.name,
        'toolTone': _toolTone.name,
        'theme': _theme,
        if (_imported case final file?)
          'imported': {
            'name': file.name,
            'light': _numbers(file.light),
            'dark': _numbers(file.dark),
            if (file.strong case (:final light, :final dark))
              'strong': {'light': _numbers(light), 'dark': _numbers(dark)},
          },
        'accent': ?_accent?.toARGB32(),
        'backdrop': _backdrop.name,
        'relief': _relief,
        'veil': _veil,
      }),
    );
    notifyListeners();
  }
}
