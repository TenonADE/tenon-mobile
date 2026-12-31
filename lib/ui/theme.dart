import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../state/appearance.dart';
import 'tokens.gen.dart';

/// 界面用到的颜色，按 token 名字取。底色来自 `tokens.gen.dart`，主题和自选强调色依次盖在上面。
class TenonColors extends ThemeExtension<TenonColors> {
  TenonColors._(String name, Tone tone, this._mode, {Appearance? appearance})
    : _tokens = {...(_mode == Brightness.dark ? _dark : _light), ..._themed(name, tone, _mode)},
      joint = appearance?.relief == true ? 'assets/wall/joint-${tone.name}-${_mode.name}.svg' : null,
      stepStyle = appearance?.stepStyle ?? StepsStyle.icons,
      toolIcons = appearance?.toolIcons ?? ToolIconStyle.grayLine,
      replyCards = appearance?.replyCards ?? true {
    if (appearance?.accent case final color?) _tokens.addAll(accentTokens(color, _tokens, _mode));
  }

  factory TenonColors.of(Appearance appearance, Brightness mode) =>
      TenonColors._(appearance.theme, appearance.tone, mode, appearance: appearance);

  /// 小样只显示主题本身，不带自选强调色。
  factory TenonColors.sample(Appearance appearance, String theme, Brightness mode) =>
      TenonColors._(theme, appearance.tone, mode);

  static final light = TenonColors._('plain', Tone.soft, Brightness.light);
  static final dark = TenonColors._('plain', Tone.soft, Brightness.dark);

  final Map<String, Color> _tokens;
  final Brightness _mode;
  final String? joint;
  final StepsStyle stepStyle;
  final ToolIconStyle toolIcons;
  final bool replyCards;

  Color operator [](String token) => _tokens[token]!;

  /// 整页的底色。
  Color get app => this['surface.app'];

  Color get card => this['surface.card'];
  Color get raised => this['surface.raised'];
  Color get field => this['surface.field'];
  Color get input => this['surface.input'];
  Color get popoverInput => this['surface.input-popover'];
  Color get panelInput => this['wall.input'];

  /// 文本框默认放在卡片里。直接放在弹层、侧栏上时按所在容器传入底色。
  InputDecoration inputDecoration({String? hint, Color? fill, BorderRadius radius = TenonRadius.md}) {
    final outline = OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none);
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: textTertiary),
      filled: true,
      fillColor: fill ?? input,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: outline,
      enabledBorder: outline,
      focusedBorder: outline.copyWith(borderSide: BorderSide(color: link, width: 2)),
      errorBorder: outline.copyWith(borderSide: BorderSide(color: error)),
      focusedErrorBorder: outline.copyWith(borderSide: BorderSide(color: error, width: 2)),
    );
  }

  Color get code => this['surface.code'];
  Color get hover => this['surface.hover'];

  /// 卡片和弹层里的选中底，半透明的中性色。
  Color get selected => this['surface.selected'];

  /// 我的消息。
  Color get mine => this['surface.mine'];

  /// 我的消息里的次要文字。
  Color get mineSecondary => this['text.mine-secondary'];

  /// 我的消息里的链接，单独调到看得清，不影响其他地方。
  Color get mineLink {
    final wall = this['wall.base'];
    final bottom = Color.alphaBlend(mine, wall);
    final top = Color.alphaBlend(this['surface.mine-top'], wall);
    return _shift(
      link,
      _mode == Brightness.light ? const Color(0xff000000) : const Color(0xffffffff),
      (color) => contrast(color, bottom) >= 4.5 && contrast(color, top) >= 4.5,
    );
  }

  /// 行内代码：强调色往正文色靠一些，底是很淡的强调色。
  TextStyle inlineCode(TextStyle style) => style.copyWith(
    color: Color.lerp(link, textPrimary, 0.25),
    backgroundColor: link.withValues(alpha: _mode == Brightness.light ? 0.12 : 0.18),
  );

  Color get textPrimary => this['text.primary'];
  Color get textBody => this['text.body'];
  Color get textSecondary => this['text.secondary'];
  Color get textTertiary => this['text.tertiary'];
  Color get borderSubtle => this['border.subtle'];

  /// 主要按钮的底，上面放 [accentText]。文字和图标用 [link]。
  Color get accent => this['accent.default'];
  Color get accentText => this['accent.text'];
  Color get link => this['accent.link'];

  /// 只用于项目内置图标和技术栈图标的中性底。
  BorderSide get avatarOutline => _mode == Brightness.dark
      ? BorderSide(
          color: DarkTokens.avatarOutline.withValues(alpha: DarkTokens.avatarOutlineOpacity),
          width: DarkTokens.avatarOutlineWidth,
        )
      : BorderSide(
          color: LightTokens.avatarOutline.withValues(alpha: LightTokens.avatarOutlineOpacity),
          width: LightTokens.avatarOutlineWidth,
        );

  /// 图标圆底的淡底，不表示选中。
  Color get tint => this['accent.tint'];

  /// 只给悬浮的圆按钮，上面放白色图标。
  Color get vivid => this['accent.vivid'];
  Color get waiting => this['status.waiting'];
  Color get waitingDot => this['status.waiting-dot'];
  Color get waitingSurface => this['status.waiting-surface'];
  Color get caution => this['status.caution'];
  Color get normal => this['status.normal'];
  Color get error => this['status.error'];

  /// 危险按钮的底，上面放白字。
  Color get errorSolid => this['status.error-solid'];
  Color get errorSurface => this['status.error-surface'];
  Color get running => this['status.running'];
  Color get success => this['status.success'];
  Color get successSurface => this['status.success-surface'];
  Color get interrupted => this['status.interrupted'];
  Color get starting => this['status.starting'];
  Color get tool => this['status.tool'];
  Color get toolRead => this['tool.read'];
  Color get toolSearch => this['tool.search'];
  Color get toolEdit => this['tool.edit'];
  Color get toolExec => this['tool.exec'];
  Color get toolThink => this['tool.think'];
  Color get toolOther => this['tool.other'];
  Color get toolFail => this['tool.fail'];
  Color get background => this['status.background'];
  List<Color> get chartColors => [link, tool, background, waitingDot, error];
  Color get unread => this['status.unread'];

  /// 卡片里的小按钮。
  List<BoxShadow> get shadow1 => [_mode == Brightness.light ? LightTokens.shadow1 : DarkTokens.shadow1];

  /// 菜单和悬浮的圆按钮。
  List<BoxShadow> get shadow2 => [_mode == Brightness.light ? LightTokens.shadow2 : DarkTokens.shadow2];

  /// 阴影从远到近画，形状随深浅切换，颜色随主题切换。
  BoxShadow _shadow(BoxShadow light, BoxShadow dark, String shade) =>
      (_mode == Brightness.light ? light : dark).copyWith(color: this['shade.$shade']);

  late final shadowLift = _shadow(LightTokens.shadowLift, DarkTokens.shadowLift, 'far');
  late final shadowCardContact = _shadow(LightTokens.shadowCardContact, DarkTokens.shadowCardContact, 'contact');
  late final shadowCardNear = _shadow(LightTokens.shadowCardNear, DarkTokens.shadowCardNear, 'near');
  late final shadowMineContact = _shadow(LightTokens.shadowMineContact, DarkTokens.shadowMineContact, 'mine-contact');
  late final shadowMineFar = _shadow(LightTokens.shadowMineFar, DarkTokens.shadowMineFar, 'mine-far');

  @override
  TenonColors copyWith() => this;

  @override
  TenonColors lerp(TenonColors? other, double t) => t < 0.5 ? this : other ?? this;
}

const _white = Color(0xffffffff);
const _black = Color(0xff000000);

/// 从自选的颜色算出其余几种，算法见 ../design/SPEC.md 的“主题”。[own] 是当前主题的其他取值。
Map<String, Color> accentTokens(Color picked, Map<String, Color> own, Brightness mode) {
  final raised = own['surface.raised']!;
  final dark = mode == Brightness.dark;
  final accent = _shift(picked, _black, (color) => contrast(color, _white) >= 4.6);
  final tint = _mix(accent, raised, dark ? 0.62 : 0.87);
  final surfaces = [
    tint,
    raised,
    own['surface.popover']!,
    own['surface.app']!,
    own['surface.field']!,
    own['wall.panel']!,
  ];
  final link = _shift(
    accent,
    dark ? _white : _black,
    (color) => surfaces.every((surface) => contrast(color, surface) >= 4.6),
  );
  return {
    'accent.default': accent,
    'accent.text': _white,
    'accent.link': link,
    'accent.focus': link,
    'accent.vivid': _shift(_mix(accent, _white, 0.15), _black, (color) => contrast(color, _white) >= 3.1),
    'accent.tint': tint,
  };
}

/// 一点点朝 [to] 调，直到满足条件，最多 100 步。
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
  int channel(double a, double b) {
    final start = (a * 255).round();
    return (start + ((b * 255).round() - start) * t).round();
  }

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

  /// 列表和工具栏里的图标，也是彩色图标的占位。
  double get icon => SizeTokens.icon[step.index];
  double get iconToolbar => SizeTokens.iconToolbar[step.index];

  /// 画出来的大小，在上面的占位里居中：项目和列表里的 Agent、电脑、小字行里的电脑。
  double get glyph => SizeTokens.glyph[step.index];
  double get glyphComputer => SizeTokens.glyphComputer[step.index];
  double get glyphSmall => SizeTokens.glyphSmall[step.index];

  /// 图标到同行文字的距离，也是下一层的缩进。
  double get indent => SizeTokens.indent[step.index];
  double get button => SizeTokens.button[step.index];

  TextStyle page(Color color) => _style(TypeTokens.page, color);
  TextStyle title(Color color) => _style(TypeTokens.title, color);
  TextStyle body(Color color, {FontWeight? weight}) => _style(TypeTokens.body, color, weight);
  TextStyle ui(Color color, {FontWeight? weight}) => _style(TypeTokens.ui, color, weight);
  TextStyle steps(Color color, {FontWeight? weight}) => _style(TypeTokens.steps, color, weight);
  TextStyle meta(Color color, {FontWeight? weight}) => _style(TypeTokens.meta, color, weight);
  TextStyle micro(Color color, {FontWeight? weight}) => _style(TypeTokens.micro, color, weight);

  /// 等宽字体。iOS 没有名为 monospace 的字体。
  TextStyle code(Color color, {FontWeight? weight}) =>
      _style(TypeTokens.code, color, weight).copyWith(fontFamily: 'monospace', fontFamilyFallback: const ['Menlo']);

  /// 输入框里的字。iOS 的浏览器聚焦小于 16 的输入框时会放大整个页面，网页版至少用 16。
  TextStyle input(TextStyle style) => kIsWeb ? style.copyWith(fontSize: max(16, style.fontSize!)) : style;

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

  /// 沿用桌面 .tn-lane 的卡片宽度，窄屏保留原有边距。
  double chatInset(double width) {
    final body = MediaQuery.textScalerOf(this).scale(TypeTokens.body.sizes[sizes.step.index]);
    return max(10, (width - 53.15 * body) / 2);
  }
}

/// 组件库自带的控件（对话框、输入框、按钮）也从这里取颜色、字号和形状。
ThemeData tenonTheme(Appearance appearance, Brightness brightness) =>
    themeOf(brightness, TenonColors.of(appearance, brightness), TenonSizes(appearance.step));

ThemeData themeOf(Brightness brightness, TenonColors colors, TenonSizes sizes) {
  const pill = StadiumBorder();
  final label = sizes.ui(colors.textBody, weight: FontWeight.w600);
  final dark = brightness == Brightness.dark;
  // 模态弹框与底部弹层共用高对比深幕遮罩与强浮空阴影（零模糊）。
  final barrier = dark ? const Color(0xB804070B) : const Color(0x8A0F172A);
  final shadow = dark ? const Color(0xE6000000) : const Color(0x660F172A);
  final border = BorderSide(color: colors['border.strong']);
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
      backgroundColor: colors['surface.popover'],
      surfaceTintColor: Colors.transparent,
      barrierColor: barrier,
      elevation: 18,
      shadowColor: shadow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: TenonRadius.xl, side: border),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors['surface.popover'],
      modalBackgroundColor: colors['surface.popover'],
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: barrier,
      elevation: 16,
      modalElevation: 16,
      shadowColor: shadow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(RadiusTokens.radiusXl)),
        side: border,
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

/// 每套主题各自的颜色。
Map<String, Color> _themed(String name, Tone tone, Brightness mode) {
  final theme = builtinThemes[name]!;
  final modes = tone == Tone.soft ? theme.soft : theme.strong;
  final colors = mode == Brightness.light ? modes.light : modes.dark;
  return {
    'accent.default': colors.accentDefault,
    'accent.link': colors.accentLink,
    'accent.vivid': colors.accentVivid,
    'accent.tint': colors.accentTint,
    'surface.app': colors.surfaceApp,
    'surface.card': colors.surfaceCard,
    'surface.sunken': colors.surfaceSunken,
    'surface.raised': colors.surfaceRaised,
    'surface.field': colors.surfaceField,
    'surface.code': colors.surfaceCode,
    'surface.block': colors.surfaceBlock,
    'surface.popover': colors.surfacePopover,
    'surface.tray': colors.surfaceTray,
    'surface.mine-top': colors.surfaceMineTop,
    'surface.mine': colors.surfaceMine,
    'wall.base': colors.wallBase,
    'wall.top-left': colors.wallTopLeft,
    'wall.top-right': colors.wallTopRight,
    'wall.bottom-right': colors.wallBottomRight,
    'wall.glow': colors.wallGlow,
    'wall.side': colors.wallSide,
    'wall.panel': colors.wallPanel,
    'border.card': colors.borderCard,
    'border.mine': colors.borderMine,
    'shade.contact': colors.shadeContact,
    'shade.near': colors.shadeNear,
    'shade.far': colors.shadeFar,
    'shade.mine-contact': colors.shadeMineContact,
    'shade.mine-far': colors.shadeMineFar,
    'accent.focus': colors.accentLink,
  };
}

/// 各主题共用的颜色。
const _light = <String, Color>{
  'accent.text': LightTokens.accentText,
  'surface.input': LightTokens.surfaceInput,
  'surface.input-popover': LightTokens.surfaceInputPopover,
  'wall.input': LightTokens.wallInput,
  'surface.selected': LightTokens.surfaceSelected,
  'surface.hover': LightTokens.surfaceHover,
  'surface.tooltip': LightTokens.surfaceTooltip,
  'surface.overlay': LightTokens.surfaceOverlay,
  'wall.selected': LightTokens.wallSelected,
  'wall.field': LightTokens.wallField,
  'wall.line': LightTokens.wallLine,
  'text.primary': LightTokens.textPrimary,
  'text.body': LightTokens.textBody,
  'text.secondary': LightTokens.textSecondary,
  'text.tertiary': LightTokens.textTertiary,
  'text.mine-secondary': LightTokens.textMineSecondary,
  'text.disabled': LightTokens.textDisabled,
  'text.tooltip': LightTokens.textTooltip,
  'border.subtle': LightTokens.borderSubtle,
  'border.default': LightTokens.borderDefault,
  'border.strong': LightTokens.borderStrong,
  'wall.veil': LightTokens.wallVeil,
  'border.card-top': LightTokens.borderCardTop,
  'border.mine-top': LightTokens.borderMineTop,
  'border.highlight': LightTokens.borderHighlight,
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
  'status.normal': LightTokens.statusNormal,
  'status.running': LightTokens.statusRunning,
  'status.tool': LightTokens.statusTool,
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
  'tool.read': LightTokens.toolRead,
  'tool.search': LightTokens.toolSearch,
  'tool.edit': LightTokens.toolEdit,
  'tool.exec': LightTokens.toolExec,
  'tool.think': LightTokens.toolThink,
  'tool.other': LightTokens.toolOther,
  'tool.fail': LightTokens.toolFail,
};

const _dark = <String, Color>{
  'accent.text': DarkTokens.accentText,
  'surface.input': DarkTokens.surfaceInput,
  'surface.input-popover': DarkTokens.surfaceInputPopover,
  'wall.input': DarkTokens.wallInput,
  'surface.selected': DarkTokens.surfaceSelected,
  'surface.hover': DarkTokens.surfaceHover,
  'surface.tooltip': DarkTokens.surfaceTooltip,
  'surface.overlay': DarkTokens.surfaceOverlay,
  'wall.selected': DarkTokens.wallSelected,
  'wall.field': DarkTokens.wallField,
  'wall.line': DarkTokens.wallLine,
  'text.primary': DarkTokens.textPrimary,
  'text.body': DarkTokens.textBody,
  'text.secondary': DarkTokens.textSecondary,
  'text.tertiary': DarkTokens.textTertiary,
  'text.mine-secondary': DarkTokens.textMineSecondary,
  'text.disabled': DarkTokens.textDisabled,
  'text.tooltip': DarkTokens.textTooltip,
  'border.subtle': DarkTokens.borderSubtle,
  'border.default': DarkTokens.borderDefault,
  'border.strong': DarkTokens.borderStrong,
  'wall.veil': DarkTokens.wallVeil,
  'border.card-top': DarkTokens.borderCardTop,
  'border.mine-top': DarkTokens.borderMineTop,
  'border.highlight': DarkTokens.borderHighlight,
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
  'status.normal': DarkTokens.statusNormal,
  'status.running': DarkTokens.statusRunning,
  'status.tool': DarkTokens.statusTool,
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
  'tool.read': DarkTokens.toolRead,
  'tool.search': DarkTokens.toolSearch,
  'tool.edit': DarkTokens.toolEdit,
  'tool.exec': DarkTokens.toolExec,
  'tool.think': DarkTokens.toolThink,
  'tool.other': DarkTokens.toolOther,
  'tool.fail': DarkTokens.toolFail,
};
