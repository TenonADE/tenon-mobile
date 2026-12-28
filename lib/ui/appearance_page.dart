import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/appearance.dart';
import '../state/picture.dart';
import '../state/tasks.dart';
import '../state/view_settings.dart';
import 'action_sheet.dart';
import 'card.dart';
import 'color_sheet.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'reply_card.dart';
import 'section.dart';
import 'segments.dart';
import 'step_rows.dart';
import 'theme.dart';
import 'theme_file.dart';
import 'tokens.gen.dart';
import 'wall.dart';

/// 设置 → 外观。选了立即生效，只存在这台手机上。
class AppearancePage extends StatelessWidget {
  const AppearancePage(this.appearance, this.view, {super.key});

  final Appearance appearance;
  final ViewSettings view;

  static const _accents = {
    'blue': Color(0xff116ab6),
    'purple': Color(0xff6a55c4),
    'green': Color(0xff137a56),
    'amber': Color(0xff8d5c0c),
    'rose': Color(0xffb23767),
  };

  Future<void> _pickImage(BuildContext context) async {
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final file = await FilePicker.pickFile(type: FileType.image);
      if (file == null) return;
      final image = await openPicture(await file.readAsBytes(), longest: 1920);
      try {
        await appearance.useImage(await toJpeg(image));
      } finally {
        image.dispose();
      }
    } on Exception {
      messenger.showSnackBar(SnackBar(content: Text(strings.imageUnreadable)));
    }
  }

  Future<void> _pickAccent(BuildContext context) async {
    final picked = await showColorSheet(context, appearance.accent ?? context.colors.accent);
    if (picked != null) appearance.accent = picked;
  }

  Future<void> _import(BuildContext context) async {
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    String result;
    try {
      final picked = await FilePicker.pickFile();
      if (picked == null) return;
      // 太大的不读进来。
      if ((await picked.length() ?? 0) > themeFileLimit) throw FormatException(strings.themeTooLarge);
      final (:file, :ignored) = parseTheme(await picked.readAsBytes(), strings);
      appearance.import(file);
      result = [
        strings.themeImported(file.name),
        if (ignored.isNotEmpty) strings.themeIgnored(ignored.join(strings.listSeparator)),
      ].join('\n');
    } on FormatException catch (error) {
      result = strings.themeImportFailed(error.message);
    } on Exception catch (error) {
      result = strings.themeImportFailed('$error');
    }
    messenger.showSnackBar(SnackBar(content: Text(result)));
  }

  Future<void> _export(BuildContext context) async {
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await FilePicker.saveFile(
        fileName: 'tenon-theme.json',
        bytes: exportTheme(appearance, strings.themeExportName),
        mimeType: 'application/json',
      );
    } on Exception catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(strings.themeExportFailed('$error'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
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
                    Section(title: strings.display, divided: true, children: _display(context)),
                    Section(title: strings.theme, children: [_themes(context)]),
                    Section(title: strings.customize, divided: true, children: _custom(context)),
                    Section(title: strings.themeFile, children: [_file(context)]),
                    Section(
                      title: strings.activityView,
                      children: [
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
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _display(BuildContext context) {
    final strings = Strings.of(context);
    return [
      _Field(
        strings.mode,
        note: appearance.fixed == null ? null : strings.modeFixed,
        child: Segments<Mode>(
          {for (final mode in Mode.values) mode: strings.modeOption(mode.name)},
          selected: appearance.shownMode,
          onChanged: appearance.fixed == null ? (mode) => appearance.mode = mode : null,
        ),
      ),
      _Field(
        strings.tone,
        note: appearance.softOnly ? strings.toneFixed : null,
        child: Segments<Tone>(
          {Tone.soft: strings.toneSoft, Tone.strong: strings.toneStrong},
          selected: appearance.toneOf(appearance.theme),
          onChanged: appearance.softOnly ? null : (tone) => appearance.tone = tone,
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
      _Field(
        strings.toolIcons,
        child: Segments(
          {for (final tone in ToolTone.values) tone: strings.toolIconsOption(tone.name)},
          selected: appearance.toolTone,
          onChanged: (tone) => appearance.toolTone = tone,
        ),
      ),
    ];
  }

  Widget _themes(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
    child: LayoutBuilder(
      builder: (_, constraints) => Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final name in [...builtinThemes.keys, if (appearance.imported != null) Appearance.own])
            SizedBox(width: ((constraints.maxWidth - 20) / 3).floorToDouble(), child: _ThemeTile(appearance, name)),
        ],
      ),
    ),
  );

  List<Widget> _custom(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final accent = appearance.accent;
    final custom = accent != null && !_accents.containsValue(accent);
    return [
      _Field(
        strings.accent,
        note: strings.accentNote,
        child: Wrap(
          children: [
            _Swatch(
              label: strings.accentOption('theme'),
              color: TenonColors.sample(appearance, appearance.theme, Theme.of(context).brightness).accent,
              selected: accent == null,
              icon: LineIcons.palette,
              onTap: () => appearance.accent = null,
            ),
            for (final MapEntry(key: name, value: color) in _accents.entries)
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
      ),
      _Field(
        strings.backdrop,
        child: Segments(
          {
            for (final backdrop in Backdrop.values)
              backdrop: backdrop == Backdrop.image && appearance.backdrop == Backdrop.image
                  ? strings.changeImage
                  : strings.backdropOption(backdrop.name),
          },
          selected: appearance.backdrop,
          onChanged: (backdrop) => backdrop == Backdrop.image ? _pickImage(context) : appearance.backdrop = backdrop,
        ),
      ),
      if (appearance.backdrop == Backdrop.theme)
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16),
          title: Text(strings.backgroundRelief, style: context.sizes.ui(colors.textPrimary)),
          value: appearance.relief,
          onChanged: (value) => appearance.relief = value,
        ),
      if (appearance.backdrop == Backdrop.image)
        _Field(
          strings.veil,
          note: strings.veilHint,
          child: SliderTheme(
            data: SliderThemeData(
              activeTrackColor: colors.link,
              inactiveTrackColor: colors.field,
              thumbColor: colors.link,
              overlayColor: colors.hover,
            ),
            child: Slider(
              max: Appearance.maxVeil.toDouble(),
              value: appearance.veil.toDouble(),
              onChanged: (value) => appearance.previewVeil(value.round()),
              onChangeEnd: (value) => appearance.veil = value.round(),
              semanticFormatterCallback: (value) => '${value.round()}%',
            ),
          ),
        ),
    ];
  }

  Widget _file(BuildContext context) {
    final strings = Strings.of(context);
    final style = FilledButton.styleFrom(
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      backgroundColor: context.colors.field,
      foregroundColor: context.colors.textPrimary,
    );
    return _Field(
      strings.themeShare,
      note: strings.themeHint,
      child: Row(
        spacing: 8,
        children: [
          for (final (label, action) in [(strings.themeImport, _import), (strings.themeExport, _export)])
            Expanded(
              child: FilledButton(style: style, onPressed: () => action(context), child: Text(label)),
            ),
        ],
      ),
    );
  }
}

/// 一项设置：名称、说明和占满一行的控件。
class _Field extends StatelessWidget {
  const _Field(this.label, {required this.child, this.note});

  final String label;
  final String? note;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(label, style: context.sizes.ui(context.colors.textPrimary)),
        if (note case final note?) Text(note, style: context.sizes.meta(context.colors.textSecondary)),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: PageCard(
        child: Wall(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Bubble(strings.previewAsk, time: '14:21'),
                MessageWithFooter(
                  text: strings.previewReply,
                  time: '14:21',
                  elapsed: const Duration(seconds: 8),
                  overlap: 8,
                  child: ReplyCard(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Row(
                          spacing: 9,
                          children: [
                            const ToolChip(ToolKind.edit),
                            Text(
                              strings.stepKind('edit'),
                              style: context.sizes.meta(colors.textBody, weight: FontWeight.w600),
                            ),
                            Expanded(
                              child: Text(
                                'settings.dart',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.sizes.code(colors.textSecondary),
                              ),
                            ),
                            Text('+42', style: context.sizes.code(colors.success)),
                            Text('−6', style: context.sizes.code(colors.error)),
                          ],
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

/// 一套主题的小样：背景、我的消息、回复和悬浮按钮的颜色。
class _ThemeTile extends StatelessWidget {
  const _ThemeTile(this.appearance, this.name);

  final Appearance appearance;
  final String name;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sample = TenonColors.sample(appearance, name, Theme.of(context).brightness);
    final selected = appearance.theme == name;
    Widget bar(Color color, {double? left, double? right, required double top, required double width}) => Positioned(
      left: left,
      right: right,
      top: top,
      width: width,
      height: 15,
      child: DecoratedBox(
        decoration: BoxDecoration(color: color, borderRadius: TenonRadius.full),
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => appearance.theme = name,
        child: Column(
          spacing: 6,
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
                    height: 92,
                    child: LayoutBuilder(
                      builder: (_, constraints) => Stack(
                        children: [
                          bar(sample.mine, right: 8, top: 12, width: constraints.maxWidth * 0.54),
                          bar(sample.raised, left: 8, top: 34, width: constraints.maxWidth * 0.62),
                          Positioned(
                            right: 8,
                            bottom: 9,
                            child: Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(color: sample.vivid, shape: BoxShape.circle),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Text(
              name == Appearance.own ? appearance.imported!.name : Strings.of(context).themeName(name),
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

  static const _rainbow = SweepGradient(
    colors: [
      Color(0xffe5534b),
      Color(0xfff0a02b),
      Color(0xff4bb36b),
      Color(0xff2a8df0),
      Color(0xff8774e1),
      Color(0xffe5534b),
    ],
  );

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
                gradient: color == null ? _rainbow : null,
              ),
              foregroundDecoration: selected
                  ? BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: color ?? context.colors.link, width: 2, strokeAlign: 3),
                    )
                  : null,
              child: icon == null ? null : LineIcon(icon!, size: 18, color: Colors.white),
            ),
          ),
        ),
      ),
    ),
  );
}
