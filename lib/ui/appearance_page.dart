import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/appearance.dart';
import '../state/tasks.dart';
import '../state/view_settings.dart';
import 'action_sheet.dart';
import 'color_sheet.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'reply_card.dart';
import 'section.dart';
import 'segments.dart';
import 'step_rows.dart';
import 'theme.dart';
import 'tokens.gen.dart';
import 'wall.dart';

/// 设置 → 外观。选了立即生效，只存在这台手机上。
class AppearancePage extends StatelessWidget {
  const AppearancePage(this.appearance, this.view, {super.key});

  final Appearance appearance;
  final ViewSettings view;

  Future<void> _pickAccent(BuildContext context) async {
    final picked = await showColorSheet(context, appearance.accent ?? context.colors.accent);
    if (picked != null) appearance.accent = picked;
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: PageArea(
        child: Column(
          children: [
            PageBar(strings.appearance),
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([appearance, view]),
                builder: (context, _) => ListView(
                  padding: EdgeInsets.only(top: 4, bottom: MediaQuery.paddingOf(context).bottom + 24),
                  children: [
                    const _Preview(),
                    Section(title: strings.theme, children: [_themes()]),
                    Section(title: strings.display, divided: true, children: _display(context)),
                    Section(title: strings.tasks, divided: true, children: _chat(context)),
                    Section(title: strings.accent, children: [_accent(context)]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _themes() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: LayoutBuilder(
      builder: (_, constraints) => Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final name in builtinThemes.keys)
            SizedBox(width: ((constraints.maxWidth - 24) / 3).floorToDouble(), child: _ThemeTile(appearance, name)),
        ],
      ),
    ),
  );

  List<Widget> _display(BuildContext context) {
    final strings = Strings.of(context);
    return [
      _Field(
        strings.mode,
        child: Segments(
          {for (final mode in Mode.values) mode: strings.modeOption(mode.name)},
          selected: appearance.mode,
          onChanged: (mode) => appearance.mode = mode,
        ),
      ),
      _Field(
        strings.tone,
        child: Segments(
          {Tone.soft: strings.toneSoft, Tone.strong: strings.toneStrong},
          selected: appearance.tone,
          onChanged: (tone) => appearance.tone = tone,
        ),
      ),
      _Field(
        strings.textSize,
        child: Segments(
          {for (final step in TextStep.values) step: strings.textSizeOption(step.name)},
          selected: appearance.step,
          onChanged: (step) => appearance.step = step,
        ),
      ),
      SettingRow(
        strings.recentRange,
        value: strings.recentRangeOption(view.range.name),
        onTap: () => showActionSheet(context, strings.recentRange, [
          for (final range in RecentRange.values)
            SheetItem(
              strings.recentRangeOption(range.name),
              checked: range == view.range,
              onTap: () => view.range = range,
            ),
        ]),
      ),
    ];
  }

  List<Widget> _chat(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    Widget toggle(String label, String? note, bool value, ValueChanged<bool> change) => SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16),
      title: Text(label, style: context.sizes.ui(colors.textPrimary)),
      subtitle: note == null ? null : Text(note, style: context.sizes.meta(colors.textSecondary)),
      value: value,
      onChanged: change,
    );
    return [
      _Field(
        strings.stepStyle,
        child: Segments(
          {for (final style in StepsStyle.values) style: strings.stepStyleOption(style.name)},
          selected: appearance.stepStyle,
          onChanged: (style) => appearance.stepStyle = style,
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          spacing: 12,
          children: [
            Text(strings.toolIcons, style: context.sizes.ui(colors.textPrimary)),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  children: [
                    for (final preset in ToolIconStyle.values)
                      _ToolIconSwatch(
                        label: strings.toolIconsOption(preset.name),
                        preset: preset,
                        selected: appearance.toolIcons == preset,
                        onTap: () => appearance.toolIcons = preset,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      toggle(
        strings.replyCards,
        strings.replyCardsNote,
        appearance.replyCards,
        (value) => appearance.replyCards = value,
      ),
      toggle(
        strings.backgroundRelief,
        appearance.replyCards ? null : strings.reliefNote,
        appearance.relief,
        (value) => appearance.relief = value,
      ),
    ];
  }

  Widget _accent(BuildContext context) {
    final strings = Strings.of(context);
    final accent = appearance.accent;
    final custom = accent != null && !accentChoices.containsValue(accent);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(strings.accentNote, style: context.sizes.meta(context.colors.textSecondary)),
          Wrap(
            children: [
              _Swatch(
                label: strings.accentOption('theme'),
                color: TenonColors.sample(appearance, appearance.theme, Theme.of(context).brightness).accent,
                selected: accent == null,
                icon: LineIcons.palette,
                onTap: () => appearance.accent = null,
              ),
              for (final MapEntry(key: name, value: color) in accentChoices.entries)
                _Swatch(
                  label: strings.accentOption(name),
                  color: color,
                  selected: accent == color,
                  onTap: () => appearance.accent = color,
                ),
              _Swatch(
                label: strings.accentOption('custom'),
                color: custom ? accent : null,
                selected: custom,
                onTap: () => _pickAccent(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field(this.label, {required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(label, style: context.sizes.ui(context.colors.textPrimary)),
        child,
      ],
    ),
  );
}

/// 用当前外观画的一小段对话。
class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      foregroundDecoration: BoxDecoration(
        borderRadius: TenonRadius.lg,
        border: Border.all(color: colors['border.card']),
      ),
      child: ClipRRect(
        borderRadius: TenonRadius.lg,
        child: Wall(
          chat: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Bubble(strings.previewAsk, time: '14:21'),
                MessageWithFooter(
                  text: strings.previewReply,
                  time: '14:21',
                  elapsed: const Duration(seconds: 8),
                  reply: true,
                  overlap: 11,
                  child: ReplyCard(
                    reply: true,
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 11),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: colors.stepStyle == StepsStyle.text
                              ? Row(
                                  spacing: SpaceTokens.space8,
                                  children: [
                                    const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: SpaceTokens.space4,
                                      children: [StepActionIcon(StepAction.edit), StepActionIcon(StepAction.execute)],
                                    ),
                                    Expanded(
                                      child: Text.rich(
                                        TextSpan(
                                          style: context.sizes.steps(colors.textSecondary),
                                          children: [
                                            TextSpan(text: strings.stepFiles('settings.dart', 'edit')),
                                            TextSpan(
                                              text: ' +12',
                                              style: TextStyle(color: colors.success),
                                            ),
                                            TextSpan(
                                              text: ' −3',
                                              style: TextStyle(color: colors.error),
                                            ),
                                            TextSpan(
                                              text: ' · ',
                                              style: TextStyle(color: colors.textTertiary.withValues(alpha: 0.45)),
                                            ),
                                            TextSpan(text: strings.stepCount('execute', 2)),
                                          ],
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                )
                              : Row(
                                  children: [
                                    const StepActionIcon(StepAction.edit),
                                    const SizedBox(width: 3),
                                    Text.rich(
                                      TextSpan(
                                        style: context.sizes.steps(colors.textSecondary),
                                        children: [
                                          TextSpan(
                                            text: '×',
                                            style: TextStyle(color: colors.textTertiary),
                                          ),
                                          const TextSpan(text: '2'),
                                          TextSpan(
                                            text: ' +12',
                                            style: TextStyle(color: colors.success),
                                          ),
                                          TextSpan(
                                            text: ' −3',
                                            style: TextStyle(color: colors.error),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 6),
                                      child: Text(
                                        '·',
                                        style: context.sizes.steps(colors.textTertiary.withValues(alpha: 0.45)),
                                      ),
                                    ),
                                    const StepActionIcon(StepAction.execute),
                                    const SizedBox(width: 3),
                                    Text.rich(
                                      TextSpan(
                                        style: context.sizes.steps(colors.textSecondary),
                                        children: [
                                          TextSpan(
                                            text: '×',
                                            style: TextStyle(color: colors.textTertiary),
                                          ),
                                          const TextSpan(text: '2'),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                        Text(strings.previewReply, style: context.sizes.body(colors.textBody)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 一套主题的小样：背景、我的消息和回复。
class _ThemeTile extends StatelessWidget {
  const _ThemeTile(this.appearance, this.name);

  final Appearance appearance;
  final String name;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sample = TenonColors.sample(appearance, name, Theme.of(context).brightness);
    final selected = appearance.theme == name;
    Widget bar(Color color, Color border, {double? left, double? right, required double top, required double width}) =>
        Positioned(
          left: left,
          right: right,
          top: top,
          width: width,
          height: 16,
          child: DecoratedBox(
            decoration: BoxDecoration(color: color, border: Border.all(color: border), borderRadius: TenonRadius.full),
          ),
        );
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => appearance.theme = name,
        child: Column(
          spacing: 8,
          children: [
            Container(
              foregroundDecoration: BoxDecoration(
                borderRadius: TenonRadius.md,
                border: Border.all(
                  color: selected ? colors.link : colors.borderSubtle,
                  width: selected ? 2 : 1,
                  strokeAlign: selected ? 3 : BorderSide.strokeAlignInside,
                ),
              ),
              child: ClipRRect(
                borderRadius: TenonRadius.md,
                child: CustomPaint(
                  painter: WallPainter(sample),
                  child: SizedBox(
                    height: 66,
                    child: LayoutBuilder(
                      builder: (_, constraints) => Stack(
                        children: [
                          bar(sample.mine, sample['border.mine'], right: 8, top: 10, width: constraints.maxWidth * 0.48),
                          bar(sample.card, sample['border.card'], left: 8, top: 34, width: constraints.maxWidth * 0.62),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Text(
              Strings.of(context).themeName(name),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: selected
                  ? context.sizes.meta(colors.textPrimary, weight: FontWeight.w600)
                  : context.sizes.meta(colors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一个颜色，圆 32、点击范围 44。[color] 为 null 时是彩虹色，表示自选。
class _Swatch extends StatelessWidget {
  const _Swatch({required this.label, required this.color, required this.selected, required this.onTap, this.icon});

  final String label;
  final Color? color;
  final bool selected;
  final LineIconData? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    excludeFromSemantics: true,
    child: Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox.square(
          dimension: 44,
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                gradient: color == null ? accentSpectrum : null,
              ),
              foregroundDecoration: selected
                  ? BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: color ?? context.colors.link, width: 2, strokeAlign: 3),
                    )
                  : null,
              child: icon == null ? null : LineIcon(icon!, size: 18, color: context.colors.accentText),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 一种工具图标预设：圆 30、点击范围 44，不配文字标签，直接排在标题右侧。
class _ToolIconSwatch extends StatelessWidget {
  const _ToolIconSwatch({required this.label, required this.preset, required this.selected, required this.onTap});

  final String label;
  final ToolIconStyle preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox.square(
            dimension: 44,
            child: Center(
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.raised,
                  border: Border.all(color: selected ? Colors.transparent : colors.borderSubtle),
                ),
                foregroundDecoration: selected
                    ? BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: colors.link, width: 2, strokeAlign: 2),
                      )
                    : null,
                child: Center(
                  child: ToolChip(ToolKind.execute, style: preset, compact: preset != ToolIconStyle.colorHalo),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
