import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/state/vault.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_mobile/ui/tokens.gen.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('自选的强调色算出的几种颜色和设计稿一致', () {
    List<String> tokens(int picked, {required bool dark}) {
      final all = accentTokens(Color(picked), dark: dark);
      return [
        for (final name in ['accent.default', 'accent.link', 'accent.vivid', 'surface.selected', 'surface.mine'])
          all[name]!.toARGB32().toRadixString(16).substring(2),
      ];
    }

    expect(tokens(0xfff0a02b, dark: false), ['92621a', '895c18', 'a27a3c', 'f1ebe1', 'eee6da']);
    expect(tokens(0xfff0a02b, dark: true), ['92621a', 'c1a57b', 'a27a3c', '48371c', '5c431c']);
    expect(tokens(0xff6a55c4, dark: true), ['6a55c4', 'a99edd', '806fcd', '38325d', '463b79']);
  });

  test('各套主题的文字在卡片、选中底和我的消息上都看得清', () async {
    final appearance = await Appearance.load(Vault());
    for (final theme in builtinThemes.keys) {
      for (final accent in [null, const Color(0xffffe14d)]) {
        for (final (mode, navy) in [(Brightness.light, false), (Brightness.dark, false), (Brightness.dark, true)]) {
          appearance
            ..theme = theme
            ..accent = accent
            ..navy = navy;
          final colors = TenonColors.of(appearance, mode);
          for (final (name, text, surface) in [
            ('按钮', colors.accentText, colors.accent),
            ('选中', colors.link, colors.selected),
            ('卡片', colors.link, colors.raised),
            ('正文', colors.textTertiary, colors.raised),
            ('我的消息', colors.textPrimary, colors.mine),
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
}
