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
    List<String> tokens(int picked, Brightness mode, {bool navy = false}) {
      appearance
        ..accent = Color(picked)
        ..navy = navy;
      final colors = TenonColors.of(appearance, mode);
      return [
        for (final name in ['accent.default', 'accent.link', 'accent.vivid', 'surface.selected', 'surface.mine'])
          colors[name].toARGB32().toRadixString(16).substring(2),
      ];
    }

    expect(tokens(0xfff0a02b, Brightness.light), ['9b681c', '895c18', 'aa7f3e', 'f2ebe1', 'e5d8c4']);
    expect(tokens(0xfff0a02b, Brightness.dark), ['9b681c', 'c2a475', 'aa7f3e', '4b391d', '61461d']);
    expect(tokens(0xff6a55c4, Brightness.dark, navy: true), ['6a55c4', 'aea4df', '806fcd', '3a386a', '474083']);
  });

  test('各套主题的文字在卡片、选中底和我的消息上都看得清', () async {
    final appearance = await Appearance.load(Vault());
    for (final theme in builtinThemes.keys) {
      for (final accent in [null, const Color(0xffffe14d), const Color(0xff202328)]) {
        for (final (mode, navy) in [(Brightness.light, false), (Brightness.dark, false), (Brightness.dark, true)]) {
          appearance
            ..theme = theme
            ..accent = accent
            ..navy = navy;
          final colors = TenonColors.of(appearance, mode);
          expect(colors.shadowMine.first, colors.shadow1.single);
          expect(colors.shadowMine.length, mode == Brightness.light ? 2 : 1);
          if (mode == Brightness.dark || accent == null) {
            expect(colors.mineSecondary(mode), colors.textSecondary);
          }
          if (mode == Brightness.light && accent == null) {
            expect(contrast(colors.mine, colors['wall.base']), greaterThanOrEqualTo(1.15), reason: theme);
          }
          for (final (name, text, surface) in [
            ('按钮', colors.accentText, colors.accent),
            ('选中', colors.link, colors.selected),
            ('卡片', colors.link, colors.raised),
            ('侧栏', colors.link, colors.sidebar),
            ('底色', colors.link, colors.app),
            ('正文', colors.textTertiary, colors.raised),
            ('我的消息', colors.textPrimary, colors.mine),
            if (mode == Brightness.light) ('消息备注', colors.mineSecondary(mode), colors.mine),
          ]) {
            expect(contrast(text, surface), greaterThanOrEqualTo(4.5), reason: '$theme $mode $navy $name');
          }
        }
      }
    }
  });

  test('重启后保留选择，换主题时自选的强调色失效', () async {
    final appearance = await Appearance.load(Vault());
    appearance
      ..mode = Mode.dark
      ..navy = true
      ..step = TextStep.large
      ..accent = const Color(0xff137a56);
    final saved = await Appearance.load(Vault());
    expect(
      (saved.mode, saved.navy, saved.step, saved.accent),
      (Mode.dark, true, TextStep.large, const Color(0xff137a56)),
    );
    saved.theme = 'mint';
    final next = await Appearance.load(Vault());
    expect((next.theme, next.accent), ('mint', null));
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

    test('不合规时拒绝并指出是哪一项', () {
      final valid = {'tenonTheme': 1, 'name': 'a', 'dark': <String, Object?>{}};
      expect(errorOf(file(valid)), isNull);
      expect(errorOf(utf8.encode('{')), strings.themeNotJson);
      expect(errorOf(file([1])), strings.themeWrongVersion(1));
      expect(errorOf(file({...valid, 'tenonTheme': 2})), strings.themeWrongVersion(1));
      expect(errorOf(file({...valid, 'name': 'a' * 41})), strings.themeBadName);
      expect(errorOf(file({'tenonTheme': 1, 'name': 'a'})), strings.themeEmpty);
      expect(errorOf(file({...valid, 'light': null})), strings.themeBadValue('light'));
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
        ..navy = true
        ..accent = const Color(0xfff0a02b);
      final before = [for (final mode in Brightness.values) TenonColors.of(appearance, mode)];
      final (file: theme, :ignored) = parseTheme(exportTheme(appearance, '我的主题'), strings);
      expect(ignored, isEmpty);
      appearance.import(theme);
      for (final (index, mode) in Brightness.values.indexed) {
        final colors = TenonColors.of(appearance, mode);
        for (final token in TenonColors.themeable) {
          expect(colors[token], before[index][token], reason: '$mode $token');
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

  testWidgets('外观预览的 Agent 卡片铺满对话栏，右边与自己的消息对齐', (tester) async {
    await openAppearance(tester);
    final lane = tester.getRect(find.byType(Bubble));
    final card = tester.getRect(find.byType(ReplyCard));
    expect(card.left, lane.left);
    expect(card.right, lane.right);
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

  testWidgets('外观页里选了立即生效，深色才有底调', (tester) async {
    final appearance = await openAppearance(tester);
    expect(find.text('深色底调'), findsNothing);
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深蓝'));
    await tester.tap(find.text('大'));
    await tester.tap(find.text('薄荷'));
    await tester.tap(find.bySemanticsLabel('紫'));
    await tester.tap(find.text('纯色'));
    await tester.pumpAndSettle();
    expect(
      (appearance.mode, appearance.navy, appearance.step, appearance.theme, appearance.accent, appearance.backdrop),
      (Mode.dark, true, TextStep.large, 'mint', const Color(0xff6a55c4), Backdrop.plain),
    );
    await tester.tap(find.bySemanticsLabel('自选颜色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('用这个颜色'));
    await tester.pumpAndSettle();
    expect(appearance.accent, const Color(0xff6a55c4));
    expect(tester.takeException(), isNull);
  });
}
