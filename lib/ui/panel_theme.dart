import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'tokens.gen.dart';

/// 把当前 Flutter 主题中面板使用的 token 传给内置面板，不在网页里复制主题表。
Map<String, Object> panelEnvironment(BuildContext context, {bool embedded = false}) {
  final colors = context.colors;
  final sizes = context.sizes;
  final scale = MediaQuery.textScalerOf(context);
  final styles = {
    'page': sizes.page(colors.textPrimary),
    'title': sizes.title(colors.textPrimary),
    'body': sizes.body(colors.textBody),
    'ui': sizes.ui(colors.textBody),
    'steps': sizes.steps(colors.textBody),
    'code': sizes.code(colors.textBody),
    'meta': sizes.meta(colors.textSecondary),
    'micro': sizes.micro(colors.textSecondary),
  };
  const tokens = [
    'accent.default',
    'accent.tint',
    'accent.vivid',
    'status.success',
    'accent.link',
    'accent.focus',
    'status.running',
    'accent.text',
    'surface.app',
    'surface.raised',
    'surface.card',
    'surface.block',
    'surface.popover',
    'surface.tray',
    'surface.mine-top',
    'surface.sunken',
    'wall.base',
    'wall.top-left',
    'wall.top-right',
    'wall.bottom-right',
    'wall.glow',
    'wall.side',
    'wall.panel',
    'wall.veil',
    'wall.line',
    'wall.field',
    'wall.selected',
    'surface.selected',
    'surface.field',
    'surface.input',
    'surface.input-popover',
    'wall.input',
    'surface.hover',
    'surface.mine',
    'surface.overlay',
    'surface.tooltip',
    'surface.code',
    'text.primary',
    'text.body',
    'text.secondary',
    'text.tertiary',
    'text.mine-secondary',
    'text.disabled',
    'text.tooltip',
    'status.caution',
    'status.error',
    'status.error-solid',
    'status.waiting',
    'border.default',
    'border.subtle',
    'border.strong',
    'border.card',
    'border.card-top',
    'border.mine',
    'border.mine-top',
    'shade.contact',
    'shade.near',
    'shade.far',
    'shade.mine-contact',
    'shade.mine-far',
    'border.highlight',
  ];
  String css(Color color) =>
      'rgba(${(color.r * 255).round()},${(color.g * 255).round()},${(color.b * 255).round()},${color.a})';
  String shadow(BoxShadow s) =>
      '${s.offset.dx}px ${s.offset.dy}px ${s.blurRadius}px ${s.spreadRadius}px ${css(s.color)}';
  final panel = css(colors['wall.panel']);
  return {
    'locale': Localizations.localeOf(context).languageCode == 'zh' ? 'zh' : 'en',
    'appearance': Theme.of(context).brightness.name,
    'theme': {
      for (final name in tokens) '--tn-${name.replaceAll('.', '-')}': css(colors[name]),
      // 内置面板的网页分别用 app、raised 做页面底色。它们和原生顶栏共用侧栏底，独立用量页仍透出背景。
      '--tn-surface-panel': embedded ? panel : 'transparent',
      if (embedded) ...{'--tn-surface-app': panel, '--tn-surface-raised': panel},
      '--tn-step': sizes.step.name,
      for (final entry in styles.entries) ...{
        '--tn-type-${entry.key}': '${scale.scale(entry.value.fontSize!)}px',
        '--tn-type-${entry.key}-line': entry.value.height.toString(),
      },
      '--tn-font-sans': '-apple-system,BlinkMacSystemFont,system-ui,sans-serif',
      '--tn-radius-sm': '${RadiusTokens.radiusSm}px',
      '--tn-radius-md': '${RadiusTokens.radiusMd}px',
      '--tn-radius-lg': '${RadiusTokens.radiusLg}px',
      '--tn-radius-xl': '${RadiusTokens.radiusXl}px',
      '--tn-radius-full': '${RadiusTokens.radiusFull}px',
      '--tn-font-mono': 'ui-monospace,Menlo,monospace',
      '--tn-space-4': '${SpaceTokens.space4}px',
      '--tn-space-8': '${SpaceTokens.space8}px',
      '--tn-space-12': '${SpaceTokens.space12}px',
      '--tn-space-16': '${SpaceTokens.space16}px',
      '--tn-size-icon': '${sizes.icon}px',
      '--tn-size-icon-toolbar': '${sizes.iconToolbar}px',
      '--tn-size-button': '${sizes.button}px',
      '--tn-shadow-1': colors.shadow1.map(shadow).join(','),
      '--tn-shadow-2': colors.shadow2.map(shadow).join(','),
      '--tn-shadow-lift': shadow(colors.shadowLift),
      '--tn-shadow-card-contact': shadow(colors.shadowCardContact),
      '--tn-shadow-card-near': shadow(colors.shadowCardNear),
      '--tn-shadow-mine-contact': shadow(colors.shadowMineContact),
      '--tn-shadow-mine-far': shadow(colors.shadowMineFar),
    },
  };
}
