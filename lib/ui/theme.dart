import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../state/appearance.dart';
import 'tokens.gen.dart';

/// 界面用到的颜色，按 token 名字取。底色来自 `tokens.gen.dart` 的三套颜色，主题和自选强调色依次盖在上面。
class TenonColors extends ThemeExtension<TenonColors> {
  const TenonColors._(this._tokens, this._shadows, {this.image, this.veil = 0, this.grayTools = false});

  /// [mode] 是最终显示的深浅，[appearance] 里的“跟随系统”由调用方算好。
  factory TenonColors.of(Appearance appearance, Brightness mode) => TenonColors._build(
    appearance,
    appearance.theme,
    mode,
    accent: appearance.accent,
    plain: appearance.backdrop == Backdrop.plain,
    image: appearance.image,
  );

  /// 选主题时的小样，不带自选的强调色和背景。
  factory TenonColors.sample(Appearance appearance, String theme, Brightness mode) =>
      TenonColors._build(appearance, theme, switch (theme == Appearance.own ? appearance.imported : null) {
        // 只有一套颜色的主题总是显示那一套。
        (name: _, light: null, dark: _) => Brightness.dark,
        (name: _, light: _, dark: null) => Brightness.light,
        _ => mode,
      });

  /// 后面的盖住前面的：底色、内置主题、导入的主题、纯色背景、自选强调色。
  factory TenonColors._build(
    Appearance appearance,
    String name,
    Brightness mode, {
    Color? accent,
    bool plain = false,
    Uint8List? image,
  }) {
    final dark = mode == Brightness.dark;
    final builtin = builtinThemes[name] ?? builtinThemes['sky']!;
    final imported = name == Appearance.own ? appearance.imported : null;
    final own = (dark ? imported?.dark : imported?.light) ?? const {};
    final (base, theme, shadows) = !dark
        ? (_light, builtin.light, const [LightTokens.shadow1, LightTokens.shadow2, LightTokens.shadowMine])
        : appearance.navy
        ? (_navy, builtin.navy, const [NavyTokens.shadow1, NavyTokens.shadow2, NavyTokens.shadowMine])
        : (_dark, builtin.dark, const [DarkTokens.shadow1, DarkTokens.shadow2, DarkTokens.shadowMine]);
    final tokens = {
      ...base,
      'accent.default': theme.accentDefault,
      'accent.link': theme.accentLink,
      'accent.focus': theme.accentLink,
      'accent.vivid': theme.accentVivid,
      'surface.selected': theme.surfaceSelected,
      'surface.mine': theme.surfaceMine,
      'wall.base': theme.wallBase,
      'wall.top-left': theme.wallTopLeft,
      'wall.top-right': theme.wallTopRight,
      'wall.bottom-right': theme.wallBottomRight,
      ...own,
    };
    return TenonColors._(
      {
        ...tokens,
        // 主题文件只写了按钮底时，其余几种由它算出。
        if (own['accent.default'] case final color?) ...{...accentTokens(color, tokens), ...own},
        if (plain)
          for (final token in base.keys)
            if (token.startsWith('wall.')) token: tokens['surface.app']!,
        if (accent != null) ...accentTokens(accent, tokens),
      },
      shadows,
      image: image,
      veil: appearance.veil / 100,
      grayTools: appearance.toolTone == ToolTone.gray,
    );
  }

  /// 默认主题。
  static const light = TenonColors._(_light, [LightTokens.shadow1, LightTokens.shadow2, LightTokens.shadowMine]);
  static const dark = TenonColors._(_dark, [DarkTokens.shadow1, DarkTokens.shadow2, DarkTokens.shadowMine]);

  /// 主题文件能改的 token。状态色和头像固定。
  static final themeable = {
    for (final token in _light.keys)
      if (!token.startsWith('status.') && !token.startsWith('avatar.')) token,
  };

  final Map<String, Color> _tokens;
  final List<BoxShadow> _shadows;

  /// 用户的背景图片，盖住渐变。[veil] 是上面那层淡化的不透明度。
  final Uint8List? image;
  final double veil;

  /// 工具图标用灰色，不用各自的颜色。
  final bool grayTools;

  Color operator [](String token) => _tokens[token]!;

  /// 整页的底色。
  Color get app => this['surface.app'];

  /// 按项目那样整片的底色。
  Color get sidebar => this['surface.sidebar'];
  Color get raised => this['surface.raised'];
  Color get field => this['surface.field'];
  Color get code => this['surface.code'];
  Color get glass => this['surface.glass'];
  Color get hover => this['surface.hover'];
  Color get selected => this['surface.selected'];

  /// 我的消息。
  Color get mine => this['surface.mine'];

  /// 自选强调色偏深时，浅色气泡里的备注向正文颜色靠近。
  Color mineSecondary(Brightness mode) => mode == Brightness.light
      ? _shift(textSecondary, textPrimary, (color) => contrast(color, mine) >= 4.5)
      : textSecondary;

  Color get textPrimary => this['text.primary'];
  Color get textBody => this['text.body'];
  Color get textSecondary => this['text.secondary'];
  Color get textTertiary => this['text.tertiary'];
  Color get borderSubtle => this['border.subtle'];

  /// 主要按钮的底，上面放 [accentText]。文字和图标用 [link]。
  Color get accent => this['accent.default'];
  Color get accentText => this['accent.text'];
  Color get link => this['accent.link'];

  /// 只给悬浮的圆按钮，上面放白色图标。
  Color get vivid => this['accent.vivid'];
  Color get waiting => this['status.waiting'];
  Color get waitingDot => this['status.waiting-dot'];
  Color get waitingSurface => this['status.waiting-surface'];
  Color get caution => this['status.caution'];
  Color get error => this['status.error'];

  /// 危险按钮的底，上面放白字。
  Color get errorSolid => this['status.error-solid'];
  Color get errorSurface => this['status.error-surface'];
  Color get running => this['status.running'];
  Color get success => this['status.success'];
  Color get successSurface => this['status.success-surface'];
  Color get interrupted => this['status.interrupted'];
  Color get starting => this['status.starting'];
  Color get background => this['status.background'];
  Color get unread => this['status.unread'];

  /// 背景上的消息和输入区。
  List<BoxShadow> get shadow1 => [_shadows[0]];

  /// 自己发出的消息。浅色主题在原来的贴边阴影上叠加柔和阴影。
  List<BoxShadow> get shadowMine => [_shadows[0], if (_shadows[2].color.a > 0) _shadows[2]];

  /// 底栏、菜单和悬浮的圆按钮。
  List<BoxShadow> get shadow2 => [_shadows[1]];

  @override
  TenonColors copyWith() => this;

  @override
  TenonColors lerp(TenonColors? other, double t) => t < 0.5 ? this : other ?? this;
}

/// 从自选的颜色算出其余几种，算法见 ../design/SPEC.md 的“主题”。[own] 是当前主题的其他取值。
Map<String, Color> accentTokens(Color picked, Map<String, Color> own) {
  const white = Color(0xffffffff);
  const black = Color(0xff000000);
  final raised = own['surface.raised']!;
  final sidebar = own['surface.sidebar']!;
  final dark = contrast(raised, white) > contrast(raised, black);
  final accent = _shift(picked, black, (color) => contrast(color, white) >= 4.6);
  final selected = _mix(accent, sidebar, dark ? 0.62 : 0.87);
  final surfaces = [selected, raised, sidebar, own['surface.app']!, own['surface.field']!];
  final link = _shift(
    accent,
    dark ? white : black,
    (color) => surfaces.every((surface) => contrast(color, surface) >= 4.6),
  );
  return {
    'accent.default': accent,
    'accent.text': white,
    'accent.link': link,
    'accent.focus': link,
    'accent.vivid': _shift(_mix(accent, white, 0.15), black, (color) => contrast(color, white) >= 3.1),
    'surface.selected': selected,
    'surface.mine': _mix(accent, sidebar, dark ? 0.45 : 0.74),
  };
}

/// 一点点朝 [to] 调，直到满足条件。导入的主题可能怎么调都不够，所以有上限。
Color _shift(Color color, Color to, bool Function(Color color) done) {
  for (var i = 0; i < 100 && !done(color); i++) {
    color = _mix(color, to, 0.06);
  }
  return color;
}

double contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

/// 每一步都取整到 8 位，和桌面算出同样的颜色。
Color _mix(Color from, Color to, double t) {
  int channel(double a, double b) => ((a * 255).round() * (1 - t) + (b * 255).round() * t).round();
  return Color.fromARGB(255, channel(from.r, to.r), channel(from.g, to.g), channel(from.b, to.b));
}

/// 当前档位的字号和尺寸。系统字号由 Flutter 再乘上去。
class TenonSizes extends ThemeExtension<TenonSizes> {
  const TenonSizes(this.step);

  final TextStep step;

  /// 单行列表的行高和两行列表的行高。
  double get row => SizeTokens.row[step.index];
  double get stepRow => SizeTokens.stepRow[step.index];
  double get rowTall => SizeTokens.rowTall[step.index];
  double get avatar => SizeTokens.avatar[step.index];

  /// 小一档的两行列表，对话用它，Domo 用上面的。
  double get rowMedium => SizeTokens.rowMedium[step.index];
  double get avatarMedium => SizeTokens.avatarMedium[step.index];

  /// 列表、工具栏和底栏里的图标。
  double get icon => SizeTokens.icon[step.index];
  double get iconToolbar => SizeTokens.iconToolbar[step.index];
  double get iconNav => SizeTokens.iconNav[step.index];

  /// 图标到同行文字的距离，也是下一层的缩进。
  double get indent => SizeTokens.indent[step.index];
  double get button => SizeTokens.button[step.index];

  TextStyle page(Color color) => _style(TypeTokens.page, color);
  TextStyle title(Color color) => _style(TypeTokens.title, color);
  TextStyle body(Color color, {FontWeight? weight}) => _style(TypeTokens.body, color, weight);
  TextStyle ui(Color color, {FontWeight? weight}) => _style(TypeTokens.ui, color, weight);
  TextStyle meta(Color color, {FontWeight? weight}) => _style(TypeTokens.meta, color, weight);
  TextStyle micro(Color color, {FontWeight? weight}) => _style(TypeTokens.micro, color, weight);

  /// 等宽字体。iOS 没有名为 monospace 的字体。
  TextStyle code(Color color, {FontWeight? weight}) =>
      _style(TypeTokens.code, color, weight).copyWith(fontFamily: 'monospace', fontFamilyFallback: const ['Menlo']);

  TextStyle _style(TypeToken token, Color color, [FontWeight? weight]) => TextStyle(
    fontSize: token.sizes[step.index],
    height: token.height,
    leadingDistribution: TextLeadingDistribution.even,
    fontWeight: weight ?? FontWeight(token.weight),
    letterSpacing: 0,
    color: color,
  );

  @override
  TenonSizes copyWith() => this;

  @override
  TenonSizes lerp(TenonSizes? other, double t) => t < 0.5 ? this : other ?? this;
}

/// 圆角，取值来自 `tokens.gen.dart`。里层比外层小一级。
abstract final class TenonRadius {
  static const sm = BorderRadius.all(Radius.circular(RadiusTokens.radiusSm));
  static const md = BorderRadius.all(Radius.circular(RadiusTokens.radiusMd));
  static const lg = BorderRadius.all(Radius.circular(RadiusTokens.radiusLg));
  static const xl = BorderRadius.all(Radius.circular(RadiusTokens.radiusXl));
  static const full = BorderRadius.all(Radius.circular(RadiusTokens.radiusFull));
}

extension TenonTheme on BuildContext {
  TenonColors get colors => Theme.of(this).extension<TenonColors>()!;
  TenonSizes get sizes => Theme.of(this).extension<TenonSizes>()!;
}

/// 组件库自带的控件（对话框、输入框、按钮）也从这里取颜色、字号和形状。
ThemeData tenonTheme(Appearance appearance, Brightness brightness) =>
    themeOf(brightness, TenonColors.of(appearance, brightness), TenonSizes(appearance.step));

ThemeData themeOf(Brightness brightness, TenonColors colors, TenonSizes sizes) {
  const pill = StadiumBorder();
  final label = sizes.ui(colors.textBody, weight: FontWeight.w600);
  return ThemeData(
    brightness: brightness,
    scaffoldBackgroundColor: colors.app,
    // 按下时只变底色，没有水波。
    splashFactory: NoSplash.splashFactory,
    highlightColor: colors.hover,
    hoverColor: colors.hover,
    colorScheme: ColorScheme.fromSeed(seedColor: colors.accent, brightness: brightness).copyWith(
      primary: colors.accent,
      onPrimary: colors.accentText,
      surface: colors.app,
      onSurface: colors.textPrimary,
      error: colors.error,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.link,
      selectionColor: colors.link.withValues(alpha: 0.3),
      selectionHandleColor: colors.link,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: colors.link),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.raised,
      shape: const RoundedRectangleBorder(borderRadius: TenonRadius.xl),
      titleTextStyle: sizes.title(colors.textPrimary),
      contentTextStyle: sizes.ui(colors.textSecondary),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.app,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(RadiusTokens.radiusXl)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: colors['surface.tooltip'],
      contentTextStyle: sizes.ui(colors['text.tooltip']),
      shape: const RoundedRectangleBorder(borderRadius: TenonRadius.lg),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: Size(64, sizes.button),
        shape: pill,
        textStyle: label,
        disabledBackgroundColor: colors.field,
        disabledForegroundColor: colors.textTertiary,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 44),
        shape: pill,
        foregroundColor: colors.link,
        textStyle: label,
      ),
    ),
    extensions: [colors, sizes],
  );
}

const _light = <String, Color>{
  'accent.default': LightTokens.accentDefault,
  'accent.link': LightTokens.accentLink,
  'accent.vivid': LightTokens.accentVivid,
  'accent.text': LightTokens.accentText,
  'accent.focus': LightTokens.accentFocus,
  'surface.selected': LightTokens.surfaceSelected,
  'surface.mine': LightTokens.surfaceMine,
  'surface.app': LightTokens.surfaceApp,
  'surface.sidebar': LightTokens.surfaceSidebar,
  'surface.sunken': LightTokens.surfaceSunken,
  'surface.raised': LightTokens.surfaceRaised,
  'surface.field': LightTokens.surfaceField,
  'surface.code': LightTokens.surfaceCode,
  'surface.glass': LightTokens.surfaceGlass,
  'surface.hover': LightTokens.surfaceHover,
  'surface.popover': LightTokens.surfacePopover,
  'surface.tooltip': LightTokens.surfaceTooltip,
  'surface.overlay': LightTokens.surfaceOverlay,
  'wall.base': LightTokens.wallBase,
  'wall.top-left': LightTokens.wallTopLeft,
  'wall.top-right': LightTokens.wallTopRight,
  'wall.bottom-right': LightTokens.wallBottomRight,
  'text.primary': LightTokens.textPrimary,
  'text.body': LightTokens.textBody,
  'text.secondary': LightTokens.textSecondary,
  'text.tertiary': LightTokens.textTertiary,
  'text.disabled': LightTokens.textDisabled,
  'text.tooltip': LightTokens.textTooltip,
  'border.subtle': LightTokens.borderSubtle,
  'border.default': LightTokens.borderDefault,
  'border.strong': LightTokens.borderStrong,
  'avatar.blue.tint': LightTokens.avatarBlueTint,
  'avatar.indigo.tint': LightTokens.avatarIndigoTint,
  'avatar.pink.tint': LightTokens.avatarPinkTint,
  'avatar.violet.tint': LightTokens.avatarVioletTint,
  'avatar.teal.tint': LightTokens.avatarTealTint,
  'avatar.green.tint': LightTokens.avatarGreenTint,
  'avatar.olive.tint': LightTokens.avatarOliveTint,
  'avatar.slate.tint': LightTokens.avatarSlateTint,
  'status.waiting': LightTokens.statusWaiting,
  'status.waiting-dot': LightTokens.statusWaitingDot,
  'status.caution': LightTokens.statusCaution,
  'status.running': LightTokens.statusRunning,
  'status.background': LightTokens.statusBackground,
  'status.error': LightTokens.statusError,
  'status.error-solid': LightTokens.statusErrorSolid,
  'status.error-surface': LightTokens.statusErrorSurface,
  'status.success': LightTokens.statusSuccess,
  'status.success-surface': LightTokens.statusSuccessSurface,
  'status.waiting-surface': LightTokens.statusWaitingSurface,
  'status.interrupted': LightTokens.statusInterrupted,
  'status.starting': LightTokens.statusStarting,
  'status.unread': LightTokens.statusUnread,
};

const _dark = <String, Color>{
  'accent.default': DarkTokens.accentDefault,
  'accent.link': DarkTokens.accentLink,
  'accent.vivid': DarkTokens.accentVivid,
  'accent.text': DarkTokens.accentText,
  'accent.focus': DarkTokens.accentFocus,
  'surface.selected': DarkTokens.surfaceSelected,
  'surface.mine': DarkTokens.surfaceMine,
  'surface.app': DarkTokens.surfaceApp,
  'surface.sidebar': DarkTokens.surfaceSidebar,
  'surface.sunken': DarkTokens.surfaceSunken,
  'surface.raised': DarkTokens.surfaceRaised,
  'surface.field': DarkTokens.surfaceField,
  'surface.code': DarkTokens.surfaceCode,
  'surface.glass': DarkTokens.surfaceGlass,
  'surface.hover': DarkTokens.surfaceHover,
  'surface.popover': DarkTokens.surfacePopover,
  'surface.tooltip': DarkTokens.surfaceTooltip,
  'surface.overlay': DarkTokens.surfaceOverlay,
  'wall.base': DarkTokens.wallBase,
  'wall.top-left': DarkTokens.wallTopLeft,
  'wall.top-right': DarkTokens.wallTopRight,
  'wall.bottom-right': DarkTokens.wallBottomRight,
  'text.primary': DarkTokens.textPrimary,
  'text.body': DarkTokens.textBody,
  'text.secondary': DarkTokens.textSecondary,
  'text.tertiary': DarkTokens.textTertiary,
  'text.disabled': DarkTokens.textDisabled,
  'text.tooltip': DarkTokens.textTooltip,
  'border.subtle': DarkTokens.borderSubtle,
  'border.default': DarkTokens.borderDefault,
  'border.strong': DarkTokens.borderStrong,
  'avatar.blue.tint': DarkTokens.avatarBlueTint,
  'avatar.indigo.tint': DarkTokens.avatarIndigoTint,
  'avatar.pink.tint': DarkTokens.avatarPinkTint,
  'avatar.violet.tint': DarkTokens.avatarVioletTint,
  'avatar.teal.tint': DarkTokens.avatarTealTint,
  'avatar.green.tint': DarkTokens.avatarGreenTint,
  'avatar.olive.tint': DarkTokens.avatarOliveTint,
  'avatar.slate.tint': DarkTokens.avatarSlateTint,
  'status.waiting': DarkTokens.statusWaiting,
  'status.waiting-dot': DarkTokens.statusWaitingDot,
  'status.caution': DarkTokens.statusCaution,
  'status.running': DarkTokens.statusRunning,
  'status.background': DarkTokens.statusBackground,
  'status.error': DarkTokens.statusError,
  'status.error-solid': DarkTokens.statusErrorSolid,
  'status.error-surface': DarkTokens.statusErrorSurface,
  'status.success': DarkTokens.statusSuccess,
  'status.success-surface': DarkTokens.statusSuccessSurface,
  'status.waiting-surface': DarkTokens.statusWaitingSurface,
  'status.interrupted': DarkTokens.statusInterrupted,
  'status.starting': DarkTokens.statusStarting,
  'status.unread': DarkTokens.statusUnread,
};

const _navy = <String, Color>{
  'accent.default': NavyTokens.accentDefault,
  'accent.link': NavyTokens.accentLink,
  'accent.vivid': NavyTokens.accentVivid,
  'accent.text': NavyTokens.accentText,
  'accent.focus': NavyTokens.accentFocus,
  'surface.selected': NavyTokens.surfaceSelected,
  'surface.mine': NavyTokens.surfaceMine,
  'surface.app': NavyTokens.surfaceApp,
  'surface.sidebar': NavyTokens.surfaceSidebar,
  'surface.sunken': NavyTokens.surfaceSunken,
  'surface.raised': NavyTokens.surfaceRaised,
  'surface.field': NavyTokens.surfaceField,
  'surface.code': NavyTokens.surfaceCode,
  'surface.glass': NavyTokens.surfaceGlass,
  'surface.hover': NavyTokens.surfaceHover,
  'surface.popover': NavyTokens.surfacePopover,
  'surface.tooltip': NavyTokens.surfaceTooltip,
  'surface.overlay': NavyTokens.surfaceOverlay,
  'wall.base': NavyTokens.wallBase,
  'wall.top-left': NavyTokens.wallTopLeft,
  'wall.top-right': NavyTokens.wallTopRight,
  'wall.bottom-right': NavyTokens.wallBottomRight,
  'text.primary': NavyTokens.textPrimary,
  'text.body': NavyTokens.textBody,
  'text.secondary': NavyTokens.textSecondary,
  'text.tertiary': NavyTokens.textTertiary,
  'text.disabled': NavyTokens.textDisabled,
  'text.tooltip': NavyTokens.textTooltip,
  'border.subtle': NavyTokens.borderSubtle,
  'border.default': NavyTokens.borderDefault,
  'border.strong': NavyTokens.borderStrong,
  'avatar.blue.tint': NavyTokens.avatarBlueTint,
  'avatar.indigo.tint': NavyTokens.avatarIndigoTint,
  'avatar.pink.tint': NavyTokens.avatarPinkTint,
  'avatar.violet.tint': NavyTokens.avatarVioletTint,
  'avatar.teal.tint': NavyTokens.avatarTealTint,
  'avatar.green.tint': NavyTokens.avatarGreenTint,
  'avatar.olive.tint': NavyTokens.avatarOliveTint,
  'avatar.slate.tint': NavyTokens.avatarSlateTint,
  'status.waiting': NavyTokens.statusWaiting,
  'status.waiting-dot': NavyTokens.statusWaitingDot,
  'status.caution': NavyTokens.statusCaution,
  'status.running': NavyTokens.statusRunning,
  'status.background': NavyTokens.statusBackground,
  'status.error': NavyTokens.statusError,
  'status.error-solid': NavyTokens.statusErrorSolid,
  'status.error-surface': NavyTokens.statusErrorSurface,
  'status.success': NavyTokens.statusSuccess,
  'status.success-surface': NavyTokens.statusSuccessSurface,
  'status.waiting-surface': NavyTokens.statusWaitingSurface,
  'status.interrupted': NavyTokens.statusInterrupted,
  'status.starting': NavyTokens.statusStarting,
  'status.unread': NavyTokens.statusUnread,
};
