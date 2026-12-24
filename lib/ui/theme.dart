import 'package:material_ui/material_ui.dart';

import 'tokens.gen.dart';

/// 界面用到的颜色，取值来自 `tokens.gen.dart`。改颜色的步骤见 `../design/README.md`。
class TenonColors extends ThemeExtension<TenonColors> {
  const TenonColors._({
    required this.app,
    required this.raised,
    required this.sunken,
    required this.textPrimary,
    required this.textBody,
    required this.textSecondary,
    required this.textTertiary,
    required this.borderSubtle,
    required this.borderDefault,
    required this.borderStrong,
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
    required this.background,
    required this.unread,
  });

  static const light = TenonColors._(
    app: LightTokens.surfaceApp,
    raised: LightTokens.surfaceRaised,
    sunken: LightTokens.surfaceSunken,
    textPrimary: LightTokens.textPrimary,
    textBody: LightTokens.textBody,
    textSecondary: LightTokens.textSecondary,
    textTertiary: LightTokens.textTertiary,
    borderSubtle: LightTokens.borderSubtle,
    borderDefault: LightTokens.borderDefault,
    borderStrong: LightTokens.borderStrong,
    accent: LightTokens.accentDefault,
    accentText: LightTokens.accentText,
    waiting: LightTokens.statusWaiting,
    waitingDot: LightTokens.statusWaitingDot,
    waitingSurface: LightTokens.statusWaitingSurface,
    error: LightTokens.statusError,
    errorSurface: LightTokens.statusErrorSurface,
    running: LightTokens.statusRunning,
    success: LightTokens.statusSuccess,
    interrupted: LightTokens.statusInterrupted,
    starting: LightTokens.statusStarting,
    background: LightTokens.statusBackground,
    unread: LightTokens.statusUnread,
  );

  static const dark = TenonColors._(
    app: DarkTokens.surfaceApp,
    raised: DarkTokens.surfaceRaised,
    sunken: DarkTokens.surfaceSunken,
    textPrimary: DarkTokens.textPrimary,
    textBody: DarkTokens.textBody,
    textSecondary: DarkTokens.textSecondary,
    textTertiary: DarkTokens.textTertiary,
    borderSubtle: DarkTokens.borderSubtle,
    borderDefault: DarkTokens.borderDefault,
    borderStrong: DarkTokens.borderStrong,
    accent: DarkTokens.accentDefault,
    accentText: DarkTokens.accentText,
    waiting: DarkTokens.statusWaiting,
    waitingDot: DarkTokens.statusWaitingDot,
    waitingSurface: DarkTokens.statusWaitingSurface,
    error: DarkTokens.statusError,
    errorSurface: DarkTokens.statusErrorSurface,
    running: DarkTokens.statusRunning,
    success: DarkTokens.statusSuccess,
    interrupted: DarkTokens.statusInterrupted,
    starting: DarkTokens.statusStarting,
    background: DarkTokens.statusBackground,
    unread: DarkTokens.statusUnread,
  );

  final Color app;
  final Color raised;
  final Color sunken;
  final Color textPrimary;
  final Color textBody;
  final Color textSecondary;
  final Color textTertiary;
  final Color borderSubtle;
  final Color borderDefault;
  final Color borderStrong;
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
  final Color background;
  final Color unread;

  @override
  TenonColors copyWith() => this;

  @override
  TenonColors lerp(TenonColors? other, double t) => t < 0.5 ? this : other ?? this;
}

/// 圆角，取值来自 `tokens.gen.dart`。
abstract final class TenonRadius {
  static const md = BorderRadius.all(Radius.circular(RadiusTokens.radiusMd));
  static const xl = BorderRadius.all(Radius.circular(RadiusTokens.radiusXl));
  static const xxl = BorderRadius.all(Radius.circular(RadiusTokens.radius2xl));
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
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: colors.raised),
    extensions: [colors],
  );
}
