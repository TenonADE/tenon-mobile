import 'dart:convert';
import 'dart:io';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/l10n/strings_zh.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/vault.dart';
import 'package:tenon_mobile/state/view_settings.dart';
import 'package:tenon_mobile/ui/appearance_page.dart';
import 'package:tenon_mobile/ui/item_rows.dart';
import 'package:tenon_mobile/ui/line_icon.dart';
import 'package:tenon_mobile/ui/reply_card.dart';
import 'package:tenon_mobile/ui/segments.dart';
import 'package:tenon_mobile/ui/step_rows.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/theme_file.dart';
import 'package:tenon_mobile/ui/tokens.gen.dart';

import 'fake_desk.dart';
import 'fake_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    folder = Directory.systemTemp.createTempSync('tenon-appearance');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
  });
  tearDown(() => folder.deleteSync(recursive: true));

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

    expect(tokens(0xfff0a02b, Brightness.light), ['9b681c', '895c18', 'aa7f3e', 'f2ebe1']);
    expect(tokens(0xfff0a02b, Brightness.dark), ['9b681c', 'c9ae85', 'aa7f3e', '4f3e25']);
    expect(tokens(0xff6a55c4, Brightness.dark, tone: Tone.strong), ['6a55c4', 'aea4df', '806fcd', '3a3768']);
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
          if (mode == Brightness.light && accent == null) {
            expect(contrast(colors.mine, colors['wall.base']), greaterThanOrEqualTo(1.15), reason: theme);
          }
          for (final (name, text, surface) in [
            ('按钮', colors.accentText, colors.accent),
            ('淡底', colors.link, colors.tint),
            ('选中', colors.textPrimary, Color.alphaBlend(colors.selected, colors.raised)),
            ('卡片', colors.link, colors.raised),
            ('弹框', colors.link, colors['surface.popover']),
            ('弹框正文', colors.textTertiary, colors['surface.popover']),
            ('内嵌卡', colors.textTertiary, colors['surface.sunken']),
            ('侧栏', colors.link, colors.sidebar),
            ('底色', colors.link, colors.app),
            ('正文', colors.textTertiary, colors.raised),
            ('行内代码', code.color!, Color.alphaBlend(code.backgroundColor!, colors.raised)),
            for (final mine in [colors.mine, colors['surface.mine-top']]) ...[
              ('我的消息', colors.textPrimary, mine),
              ('消息备注', colors.mineSecondary, mine),
              ('消息链接', colors.mineLink, mine),
            ],
          ]) {
            expect(contrast(text, surface), greaterThanOrEqualTo(4.5), reason: '$theme $accent $mode $tone $name');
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
      ..accent = const Color(0xff137a56);
    final saved = await Appearance.load(Vault());
    expect(
      (saved.mode, saved.tone, saved.step, saved.accent),
      (Mode.dark, Tone.strong, TextStep.large, const Color(0xff137a56)),
    );
    saved.theme = 'mint';
    final next = await Appearance.load(Vault());
    expect((next.theme, next.accent), ('mint', null));
  });

  test('旧版存的深色底调：深蓝转成浓，石墨和没存过的转成淡，其余设置不变', () async {
    for (final (saved, tone) in [
      ({'navy': true}, Tone.strong),
      ({'navy': false}, Tone.soft),
      (<String, Object?>{}, Tone.soft),
      ({'navy': true, 'tone': 'soft'}, Tone.soft),
    ]) {
      await Vault().saveAppearance({...saved, 'mode': 'light', 'theme': 'rose'});
      final appearance = await Appearance.load(Vault());
      expect((appearance.tone, appearance.mode, appearance.theme), (tone, Mode.light, 'rose'));
    }
  });

  test('浓淡在深浅色下都换颜色和压印，纯色和图片背景没有压印', () async {
    final appearance = await Appearance.load(Vault());
    for (final mode in Brightness.values) {
      appearance.tone = Tone.soft;
      final soft = TenonColors.of(appearance, mode);
      appearance.tone = Tone.strong;
      final strong = TenonColors.of(appearance, mode);
      expect(strong['wall.base'], isNot(soft['wall.base']));
      expect(soft.joint, 'assets/wall/joint-soft-${mode.name}.svg');
      expect(strong.joint, 'assets/wall/joint-strong-${mode.name}.svg');
    }
    appearance.backdrop = Backdrop.plain;
    expect(TenonColors.of(appearance, Brightness.light).joint, isNull);
    await appearance.useImage(pixel);
    expect(TenonColors.of(appearance, Brightness.light).joint, isNull);
  });

  test('背景图片存在本机，换成别的背景时删掉', () async {
    final appearance = await Appearance.load(Vault());
    await appearance.useImage(pixel);
    appearance.veil = 60;
    final file = File('${folder.path}/background.jpg');
    expect(file.existsSync(), isTrue);
    final saved = await Appearance.load(Vault());
    expect((saved.backdrop, saved.veil), (Backdrop.image, 60));
    expect(TenonColors.of(saved, Brightness.light).image, pixel);
    saved.backdrop = Backdrop.plain;
    final colors = TenonColors.of(saved, Brightness.dark);
    expect((colors.image, colors['wall.top-left']), (null, colors.app));
    await pumpEventQueue();
    expect(file.existsSync(), isFalse);
    // 文件没了就回到跟随主题。
    saved.backdrop = Backdrop.image;
    expect((await Appearance.load(Vault())).backdrop, Backdrop.theme);
  });

  group('主题文件', () {
    final strings = StringsZh();
    List<int> file(Object? json) => utf8.encode(jsonEncode(json));
    String? errorOf(List<int> bytes) {
      try {
        parseTheme(bytes, strings);
        return null;
      } on FormatException catch (error) {
        return error.message;
      }
    }

    test('导入后启用，没写的强调色由按钮底算出，只有一套时固定深浅', () async {
      final appearance = await Appearance.load(Vault());
      final (file: theme, :ignored) = parseTheme(
        file({
          'tenonTheme': 1,
          'name': ' 森林 ',
          'light': {'accent.default': '#1f6b52', 'wall.base': '#e8f', 'radius.xl': '14px', 'status.error': '#000000'},
        }),
        strings,
      );
      expect(theme.name, '森林');
      expect(ignored, ['status.error']);
      appearance.import(theme);
      final saved = await Appearance.load(Vault());
      expect((saved.theme, saved.shownMode, saved.mode), (Appearance.own, Mode.light, Mode.system));
      final colors = TenonColors.of(saved, Brightness.light);
      expect(colors.accent, const Color(0xff1f6b52));
      expect(colors['wall.base'], const Color(0xffee88ff));
      expect(colors.link, const Color(0xff1f6b52));
      saved.accent = const Color(0xff6a55c4);
      expect(TenonColors.of(saved, Brightness.light).accent, const Color(0xff6a55c4));
      // 换回内置主题后还能再选它。
      saved.theme = 'mint';
      expect((saved.shownMode, saved.imported?.name), (Mode.system, '森林'));
    });

    test('没有浓档的旧主题固定用淡，有浓档的可以切换', () async {
      final appearance = await Appearance.load(Vault());
      appearance.tone = Tone.strong;
      final old = {
        'tenonTheme': 1,
        'name': '旧主题',
        'dark': {'surface.mine': '#123456', 'surface.raised': '#222222'},
      };
      appearance.import(parseTheme(file(old), strings).file);
      var saved = await Appearance.load(Vault());
      expect((saved.softOnly, saved.toneOf(Appearance.own), saved.tone), (true, Tone.soft, Tone.strong));
      final colors = TenonColors.of(saved, Brightness.dark);
      expect(colors.joint, 'assets/wall/joint-soft-dark.svg');
      // 没写的跟着写了的走。
      expect(colors['surface.mine-top'], const Color(0xff123456));
      expect(colors['surface.popover'], const Color(0xff222222));
      final exported = jsonDecode(utf8.decode(exportTheme(saved, 'a'))) as Map<String, Object?>;
      expect(exported.keys, ['tenonTheme', 'name', 'dark']);

      final both = {
        ...old,
        'strong': {
          'dark': {'surface.raised': '#333333'},
        },
      };
      saved.import(parseTheme(file(both), strings).file);
      saved = await Appearance.load(Vault());
      expect((saved.softOnly, saved.toneOf(Appearance.own)), (false, Tone.strong));
      expect(TenonColors.of(saved, Brightness.dark).raised, const Color(0xff333333));
      expect(TenonColors.of(saved, Brightness.dark).mine, const Color(0xff123456));
      saved.tone = Tone.soft;
      expect(TenonColors.of(saved, Brightness.dark).raised, const Color(0xff222222));
    });

    test('不合规时拒绝并指出是哪一项', () {
      final valid = {'tenonTheme': 1, 'name': 'a', 'dark': <String, Object?>{}};
      expect(errorOf(file(valid)), isNull);
      expect(errorOf(utf8.encode('{')), strings.themeNotJson);
      expect(errorOf(file([1])), strings.themeWrongVersion(1));
      expect(errorOf(file({...valid, 'tenonTheme': 2})), strings.themeWrongVersion(1));
      expect(errorOf(file({...valid, 'name': 'a' * 41})), strings.themeBadName);
      expect(errorOf(file({'tenonTheme': 1, 'name': 'a'})), strings.themeEmpty);
      expect(errorOf(file({...valid, 'light': null})), strings.themeBadValue('light'));
      expect(errorOf(file({...valid, 'strong': 1})), strings.themeBadValue('strong'));
      expect(
        errorOf(
          file({
            ...valid,
            'strong': {
              'dark': {'accent.link': 'red'},
            },
          }),
        ),
        strings.themeBadValue('strong · dark · accent.link'),
      );
      for (final (token, value) in [
        ('accent.link', 'red'),
        ('surface.app', 1),
        ('radius.sm', '8'),
        ('font.sans', 'a;b'),
      ]) {
        expect(
          errorOf(
            file({
              ...valid,
              'dark': {token: value},
            }),
          ),
          strings.themeBadValue('dark · $token'),
        );
      }
      expect(errorOf(List.filled(themeFileLimit + 1, 32)), strings.themeTooLarge);
    });

    test('导出的文件再导入，颜色不变', () async {
      final appearance = await Appearance.load(Vault());
      appearance
        ..theme = 'rose'
        ..tone = Tone.strong
        ..accent = const Color(0xfff0a02b);
      final shown = [
        for (final tone in Tone.values)
          for (final mode in Brightness.values) (tone, mode),
      ];
      final before = [for (final (tone, mode) in shown) TenonColors.of(appearance, mode, tone: tone)];
      final (file: theme, :ignored) = parseTheme(exportTheme(appearance, '我的主题'), strings);
      expect(ignored, isEmpty);
      appearance.import(theme);
      for (final (index, (tone, mode)) in shown.indexed) {
        final colors = TenonColors.of(appearance, mode, tone: tone);
        for (final token in TenonColors.themeable) {
          expect(colors[token], before[index][token], reason: '$tone $mode $token');
        }
      }
    });
  });

  Future<Appearance> openAppearance(WidgetTester tester) async {
    tester
      ..usePhone()
      ..view.physicalSize = const Size(390 * 3, 1600 * 3);
    final (appearance, view) = (await tester.runAsync(
      () async => (await Appearance.load(Vault()), await ViewSettings.load(Vault())),
    ))!;
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: appearance,
        builder: (_, _) => MaterialApp(
          theme: tenonTheme(appearance, Brightness.light),
          darkTheme: tenonTheme(appearance, Brightness.dark),
          themeMode: ThemeMode.values.byName(appearance.shownMode.name),
          localizationsDelegates: const [Strings.delegate, ...GlobalMaterialLocalizations.delegates],
          supportedLocales: Strings.supportedLocales,
          home: AppearancePage(appearance, view),
        ),
      ),
    );
    return appearance;
  }

  testWidgets('系统文件选择器读取失败时提示导入失败，保留当前主题', (tester) async {
    final appearance = await openAppearance(tester);
    final theme = appearance.theme;
    final before = FilePickerPlatform.instance;
    addTearDown(() => FilePickerPlatform.instance = before);
    FilePickerPlatform.instance = FakePicker(Uint8List(0))..failure = PlatformException(code: 'unknown_path');
    await tester.ensureVisible(find.text('导入…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入…'));
    await tester.pumpAndSettle();
    expect(find.textContaining('没能导入主题'), findsOneWidget);
    expect(appearance.theme, theme);
  });

  testWidgets('导入的主题没有浓档时，浓淡显示为淡且不能改', (tester) async {
    final appearance = await openAppearance(tester);
    appearance
      ..tone = Tone.strong
      ..import((name: '旧主题', light: const {}, dark: const {}, strong: null));
    await tester.pumpAndSettle();
    expect(find.text('当前主题只有淡的一种，换一个主题后可以再选。'), findsOneWidget);
    final segments = tester.widget<Segments<Tone>>(find.byType(Segments<Tone>));
    expect((segments.selected, segments.onChanged), (Tone.soft, null));
  });

  testWidgets('外观预览的 Agent 卡片铺满对话栏，右边与自己的消息对齐', (tester) async {
    await openAppearance(tester);
    final lane = tester.getRect(find.byType(Bubble));
    final card = tester.getRect(find.byType(ReplyCard));
    expect(card.left, lane.left);
    expect(card.right, lane.right);
  });

  testWidgets('背景浮雕默认开启，关闭后保存在本机，纯色背景隐藏开关', (tester) async {
    final appearance = await openAppearance(tester);
    final relief = find.text('背景浮雕');
    expect(appearance.relief, isTrue);
    await tester.tap(relief);
    await tester.pumpAndSettle();
    expect(TenonColors.of(appearance, Brightness.light).joint, isNull);
    final saved = (await tester.runAsync(() => Appearance.load(Vault())))!;
    expect(saved.relief, isFalse);
    await tester.tap(find.text('纯色'));
    await tester.pumpAndSettle();
    expect(relief, findsNothing);
    await tester.tap(find.text('跟随主题').last);
    await tester.pumpAndSettle();
    await tester.tap(relief);
    await tester.pumpAndSettle();
    expect(TenonColors.of(appearance, Brightness.dark).joint, isNotNull);
  });

  testWidgets('工具图标选灰色后预览跟着变，重启后保留', (tester) async {
    final appearance = await openAppearance(tester);
    Color? icon() =>
        tester.widget<LineIcon>(find.descendant(of: find.byType(ToolChip), matching: find.byType(LineIcon))).color;
    expect(appearance.toolTone, ToolTone.color);
    expect(icon(), Colors.white);
    await tester.tap(find.text('灰色'));
    await tester.pumpAndSettle();
    expect(icon(), TenonColors.light.textSecondary);
    expect((await tester.runAsync(() => Appearance.load(Vault())))!.toolTone, ToolTone.gray);
  });

  testWidgets('外观页里选了立即生效，浓淡在深浅色下都能选', (tester) async {
    final appearance = await openAppearance(tester);
    await tester.tap(find.text('浓'));
    expect(appearance.tone, Tone.strong);
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('淡'));
    expect(appearance.tone, Tone.soft);
    await tester.tap(find.text('浓'));
    await tester.tap(find.text('大'));
    await tester.tap(find.text('薄荷'));
    await tester.tap(find.bySemanticsLabel('紫'));
    await tester.tap(find.text('纯色'));
    await tester.pumpAndSettle();
    expect(
      (appearance.mode, appearance.tone, appearance.step, appearance.theme, appearance.accent, appearance.backdrop),
      (Mode.dark, Tone.strong, TextStep.large, 'mint', const Color(0xff6a55c4), Backdrop.plain),
    );
    await tester.tap(find.bySemanticsLabel('自选颜色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('用这个颜色'));
    await tester.pumpAndSettle();
    expect(appearance.accent, const Color(0xff6a55c4));
    expect(tester.takeException(), isNull);
  });
}
