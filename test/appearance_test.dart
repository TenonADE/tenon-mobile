import 'dart:ui' as ui;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/vault.dart';
import 'package:tenon_mobile/ui/card.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/tokens.gen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('我的消息中央只保留渐变的透明度，不叠加画笔透明度或外阴影', () async {
    const side = 97;
    const size = Size.square(97);
    for (final colors in [TenonColors.light, TenonColors.dark]) {
      final recorder = ui.PictureRecorder();
      CardPainter(colors, radius: TenonRadius.lg, mine: true).paint(Canvas(recorder), size);
      final picture = recorder.endRecording();
      addTearDown(picture.dispose);
      final image = await picture.toImage(side, side);
      addTearDown(image.dispose);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      const center = side ~/ 2;
      final alpha = bytes.getUint8((center * side + center) * 4 + 3);
      final expected = (colors['surface.mine-top'].a + colors.mine.a) * 255 / 2;
      expect(alpha, closeTo(expected, 1));
    }
  });

  test('未保存或取值失效的字段用默认值，不覆盖其他有效选择', () async {
    final vault = Vault();
    final initial = await Appearance.load(vault);
    expect((initial.mode, initial.tone, initial.step), (Mode.system, Tone.soft, TextStep.standard));
    expect(
      (initial.theme, initial.stepStyle, initial.toolIcons, initial.relief, initial.replyCards, initial.accent),
      ('plain', StepsStyle.icons, ToolIconStyle.grayLine, false, true, null),
    );
    await vault.saveAppearance({
      'theme': 'removed',
      'mode': 'dark',
      'tone': 'invalid',
      'stepStyle': 'unknown',
      'toolTone': 3,
      'accent': 'invalid',
      'replyCards': 'no',
      'relief': true,
    });
    final loaded = await Appearance.load(vault);
    expect(
      (loaded.theme, loaded.mode, loaded.tone, loaded.stepStyle, loaded.toolIcons),
      ('plain', Mode.dark, Tone.soft, StepsStyle.icons, ToolIconStyle.grayLine),
    );
    expect((loaded.accent, loaded.replyCards, loaded.relief), (null, true, true));
    expect((await vault.appearance())['theme'], 'removed');

    // 兼容旧版 toolTone: gray / color 持久化字段。
    await vault.saveAppearance({'toolTone': 'color'});
    expect((await Appearance.load(vault)).toolIcons, ToolIconStyle.colorDuotone);
    await vault.saveAppearance({'toolTone': 'gray'});
    expect((await Appearance.load(vault)).toolIcons, ToolIconStyle.grayLine);
  });

  test('自选的强调色算出的几种颜色和桌面一致', () async {
    final appearance = await Appearance.load(Vault());
    List<String> tokens(int picked, Brightness mode, {Tone tone = Tone.soft}) {
      appearance
        ..accent = Color(picked)
        ..tone = tone;
      final colors = TenonColors.of(appearance, mode);
      return [
        for (final name in ['accent.default', 'accent.link', 'accent.vivid', 'accent.tint'])
          colors[name].toARGB32().toRadixString(16).substring(2),
      ];
    }

    expect(tokens(0xfff08a18, Brightness.light), ['f08a18', '9b5a11', 'f08a18', 'f7ece0']);
    expect(tokens(0xfff08a18, Brightness.dark), ['f08a18', 'f08a18', 'f08a18', '583e22']);
    expect(tokens(0xff8462ff, Brightness.dark, tone: Tone.strong), ['8462ff', '997cff', '8462ff', '362d58']);
    expect(tokens(0xff202328, Brightness.dark, tone: Tone.strong), ['202328', '87898a', '202328', '1c1c20']);
  });

  test('自选强调色不改我的消息的底，只改里面的链接', () async {
    final appearance = await Appearance.load(Vault());
    appearance.theme = 'amber';
    final own = TenonColors.of(appearance, Brightness.light);
    appearance.accent = const Color(0xff6a55c4);
    final picked = TenonColors.of(appearance, Brightness.light);
    expect(picked.mine, own.mine);
    expect(picked['surface.mine-top'], own['surface.mine-top']);
    expect(picked.mineLink, isNot(own.mineLink));
  });

  test('各套主题的文字在卡片、选中底和我的消息上都看得清', () async {
    final appearance = await Appearance.load(Vault());
    for (final theme in builtinThemes.keys) {
      for (final accent in [null, const Color(0xffffe14d), const Color(0xff202328)]) {
        for (final (mode, tone) in [
          for (final mode in Brightness.values)
            for (final tone in Tone.values) (mode, tone),
        ]) {
          appearance
            ..theme = theme
            ..accent = accent
            ..tone = tone;
          final colors = TenonColors.of(appearance, mode);
          final code = colors.inlineCode(const TextStyle());
          final wall = colors['wall.base'];
          final card = Color.alphaBlend(colors.card, wall);
          final mines = [Color.alphaBlend(colors.mine, wall), Color.alphaBlend(colors['surface.mine-top'], wall)];
          final where = '$theme $accent $mode $tone';
          expect(colors['border.mine'].a, greaterThan(0), reason: where);
          expect(code.backgroundColor!.a, closeTo(mode == Brightness.light ? 0.055 : 0.085, 0.005), reason: where);
          expect(colors.normal, colors.accent, reason: where);
          if (accent == null) {
            for (final mine in mines) {
              expect(contrast(colors.accent, mine), greaterThanOrEqualTo(2.0), reason: where);
            }
          }
          expect(contrast(colors.accentText, colors.accent), greaterThanOrEqualTo(2.2), reason: '$where 按钮');
          for (final (name, text, surface, least) in [
            ('淡底', colors.link, colors.tint, 3.5),
            ('选中', colors.textPrimary, Color.alphaBlend(colors.selected, colors.raised), 4.5),
            ('卡片', colors.link, card, 3.8),
            ('灰底卡片', colors.link, colors.raised, 3.8),
            ('中性底', colors.link, colors.field, 3.4),
            ('弹框', colors.link, colors['surface.popover'], 3.8),
            ('弹框正文', colors.textTertiary, colors['surface.popover'], 4.5),
            ('内嵌卡', colors.textTertiary, colors['surface.sunken'], 4.5),
            ('侧栏', colors.link, colors['wall.panel'], 2.9),
            ('底色', colors.link, colors.app, 3.1),
            ('正文', colors.textTertiary, colors.raised, 4.5),
            ('行内代码', code.color!, Color.alphaBlend(code.backgroundColor!, colors.raised), 4.5),
            for (final mine in mines) ...[
              ('我的消息', colors.textPrimary, mine, 4.5),
              ('消息备注', colors.mineSecondary, mine, 4.5),
              ('消息链接', colors.mineLink, mine, 4.5),
            ],
          ]) {
            expect(contrast(text, surface), greaterThanOrEqualTo(least), reason: '$theme $accent $mode $tone $name');
          }
        }
      }
    }
  });

  test('各套主题未聚焦的输入底和容器可区分，正文和提示可读', () async {
    final appearance = await Appearance.load(Vault());
    for (final theme in builtinThemes.keys) {
      for (final tone in Tone.values) {
        appearance
          ..theme = theme
          ..tone = tone;
        for (final mode in Brightness.values) {
          final colors = TenonColors.of(appearance, mode);
          for (final (base, fill, hint) in [
            (colors.raised, colors.input, colors.textTertiary),
            (colors['surface.sunken'], colors.input, colors.textTertiary),
            (colors['surface.popover'], colors.popoverInput, colors.textTertiary),
            (colors['wall.panel'], colors.panelInput, colors.textTertiary),
            (colors.field, colors.input, colors.textBody),
            (Color.alphaBlend(colors.selected, colors.field), colors.input, colors.textBody),
          ]) {
            final input = Color.alphaBlend(fill, base);
            final where = '$theme $tone $mode $base';
            expect(contrast(input, base), greaterThanOrEqualTo(1.2), reason: where);
            expect(contrast(colors.textPrimary, input), greaterThanOrEqualTo(4.5), reason: where);
            expect(contrast(hint, input), greaterThanOrEqualTo(4.5), reason: where);
          }
        }
      }
    }
  });

  test('深浅主题的弹框和底部弹层使用浮起底色、描边、深幕遮罩和强阴影', () {
    for (final (mode, colors, expectedBarrier) in [
      (Brightness.light, TenonColors.light, const Color(0x8A0F172A)),
      (Brightness.dark, TenonColors.dark, const Color(0xB804070B)),
    ]) {
      final theme = themeOf(mode, colors, const TenonSizes(TextStep.standard));
      final dialog = theme.dialogTheme;
      expect(dialog.backgroundColor, colors['surface.popover']);
      expect(dialog.surfaceTintColor, Colors.transparent);
      expect(dialog.barrierColor, expectedBarrier);
      expect(dialog.elevation, greaterThanOrEqualTo(16));
      expect(dialog.shadowColor, isNotNull);
      final dialogShape = dialog.shape! as RoundedRectangleBorder;
      expect(dialogShape.side.color, colors['border.strong']);

      final sheet = theme.bottomSheetTheme;
      expect(sheet.backgroundColor, colors['surface.popover']);
      expect(sheet.modalBackgroundColor, colors['surface.popover']);
      expect(sheet.surfaceTintColor, Colors.transparent);
      expect(sheet.modalBarrierColor, expectedBarrier);
      expect(sheet.modalElevation, greaterThanOrEqualTo(16));
      expect(sheet.shadowColor, isNotNull);
      final sheetShape = sheet.shape! as RoundedRectangleBorder;
      expect(sheetShape.side.color, colors['border.strong']);
    }
  });

  test('重启后保留选择，换主题时自选的强调色失效', () async {
    final appearance = await Appearance.load(Vault());
    appearance
      ..mode = Mode.dark
      ..tone = Tone.strong
      ..step = TextStep.large
      ..theme = 'sky'
      ..replyCards = false
      ..stepStyle = StepsStyle.text
      ..toolIcons = ToolIconStyle.colorHalo
      ..relief = true
      ..accent = const Color(0xff137a56);
    final saved = await Appearance.load(Vault());
    expect(
      (saved.mode, saved.tone, saved.step, saved.accent),
      (Mode.dark, Tone.strong, TextStep.large, const Color(0xff137a56)),
    );
    expect(
      (saved.theme, saved.replyCards, saved.stepStyle, saved.toolIcons, saved.relief),
      ('sky', false, StepsStyle.text, ToolIconStyle.colorHalo, true),
    );
    saved.theme = 'mint';
    final next = await Appearance.load(Vault());
    expect((next.theme, next.accent), ('mint', null));
  });

  test('开启浮雕时压印随浓淡和深浅变化', () async {
    final appearance = await Appearance.load(Vault());
    expect(TenonColors.of(appearance, Brightness.light).joint, isNull);
    appearance.relief = true;
    for (final mode in Brightness.values) {
      appearance.tone = Tone.soft;
      final soft = TenonColors.of(appearance, mode);
      appearance.tone = Tone.strong;
      final strong = TenonColors.of(appearance, mode);
      expect(strong['wall.base'], isNot(soft['wall.base']));
      expect(soft.joint, 'assets/wall/joint-soft-${mode.name}.svg');
      expect(strong.joint, 'assets/wall/joint-strong-${mode.name}.svg');
    }
  });
}
