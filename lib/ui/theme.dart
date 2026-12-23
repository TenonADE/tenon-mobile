import 'package:material_ui/material_ui.dart';

/// 颜色取自 `desktop/tokens/` 的同名语义 token，两边要一起改。
class TenonColors extends ThemeExtension<TenonColors> {
  const TenonColors._({
    required this.app,
    required this.raised,
    required this.sunken,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.borderSubtle,
    required this.borderDefault,
    required this.accent,
    required this.accentText,
    required this.waiting,
    required this.waitingDot,
    required this.waitingSurface,
    required this.error,
    required this.errorSurface,
    required this.running,
    required this.success,
    required this.interrupted,
    required this.starting,
  });

  static const light = TenonColors._(
    app: Color(0xffffffff),
    raised: Color(0xffffffff),
    sunken: Color(0xfff6f6f5),
    textPrimary: Color(0xff1b1b1d),
    textSecondary: Color(0xff66666b),
    textTertiary: Color(0xff69696f),
    borderSubtle: Color(0x0d000000),
    borderDefault: Color(0x13000000),
    accent: Color(0xff2c63c9),
    accentText: Color(0xffffffff),
    waiting: Color(0xffab4f02),
    waitingDot: Color(0xfff07a12),
    waitingSurface: Color(0xfffdf0e4),
    error: Color(0xffc23b2f),
    errorSurface: Color(0xfffbeeec),
    running: Color(0xff2c63c9),
    success: Color(0xff237a4a),
    interrupted: Color(0xff69696f),
    starting: Color(0xffb4b4b9),
  );

  static const dark = TenonColors._(
    app: Color(0xff151517),
    raised: Color(0xff1c1c1f),
    sunken: Color(0xff19191b),
    textPrimary: Color(0xffececee),
    textSecondary: Color(0xff9b9ba2),
    textTertiary: Color(0xff85858d),
    borderSubtle: Color(0x0fffffff),
    borderDefault: Color(0x14ffffff),
    accent: Color(0xff6ba1ff),
    accentText: Color(0xff0b1424),
    waiting: Color(0xffff9433),
    waitingDot: Color(0xffff9433),
    waitingSurface: Color(0xff33261a),
    error: Color(0xffee7a6f),
    errorSurface: Color(0xff332120),
    running: Color(0xff6ba1ff),
    success: Color(0xff55b97f),
    interrupted: Color(0xff85858d),
    starting: Color(0xff5a5a61),
  );

  final Color app;
  final Color raised;
  final Color sunken;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color borderSubtle;
  final Color borderDefault;
  final Color accent;
  final Color accentText;
  final Color waiting;
  final Color waitingDot;
  final Color waitingSurface;
  final Color error;
  final Color errorSurface;
  final Color running;
  final Color success;
  final Color interrupted;
  final Color starting;

  @override
  TenonColors copyWith() => this;

  @override
  TenonColors lerp(TenonColors? other, double t) => t < 0.5 ? this : other ?? this;
}

/// 圆角，取自 `desktop/tokens/primitive.json`。
abstract final class TenonRadius {
  static const md = BorderRadius.all(Radius.circular(8));
  static const xl = BorderRadius.all(Radius.circular(12));
  static const xxl = BorderRadius.all(Radius.circular(16));
}

extension TenonTheme on BuildContext {
  TenonColors get colors => Theme.of(this).extension<TenonColors>()!;
}

ThemeData tenonTheme(Brightness brightness) {
  final colors = brightness == Brightness.light ? TenonColors.light : TenonColors.dark;
  return ThemeData(
    brightness: brightness,
    scaffoldBackgroundColor: colors.app,
    colorScheme: ColorScheme.fromSeed(seedColor: colors.accent, brightness: brightness).copyWith(
      primary: colors.accent,
      onPrimary: colors.accentText,
      surface: colors.app,
      onSurface: colors.textPrimary,
      error: colors.error,
    ),
    extensions: [colors],
  );
}
