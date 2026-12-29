import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/install_page.dart';
import 'package:tenon_mobile/ui/pair_page.dart';

import 'fake_desk.dart';

void main() {
  // kIsWeb 在这里恒为 false，只能核对源码。漏了的输入框在 iOS 网页版会让页面放大。
  test('输入框的字号都经过 sizes.input', () {
    var fields = 0;
    for (final file in Directory('lib/ui').listSync().whereType<File>()) {
      final text = file.readAsStringSync();
      final count = RegExp(r'\bText(Form)?Field\(').allMatches(text).length;
      expect('sizes.input('.allMatches(text).length, count, reason: file.path);
      fields += count;
    }
    expect(fields, greaterThan(0));
  });

  Future<Computers> open(WidgetTester t) async {
    t.usePhone();
    FlutterSecureStorage.setMockInitialValues({});
    final computers = (await t.runAsync(() => Computers.load(askToSave: true)))!;
    addTearDown(computers.dispose);
    await t.pumpWidget(TenonApp(computers, installFirst: true));
    await t.pumpAndSettle();
    return computers;
  }

  testWidgets('iPhone 浏览器先引导添加到主屏幕，跳过后才配对，默认保存，配对前弹框说明风险', (t) async {
    await open(t);
    expect(find.byType(InstallPage), findsOneWidget);
    expect(find.text('选“添加到主屏幕”，再点“添加”'), findsOneWidget);
    expect(find.textContaining('约 7 天'), findsOneWidget);
    await t.tap(find.text('继续在浏览器里使用'));
    await t.pumpAndSettle();
    expect(find.byType(PairPage), findsOneWidget);
    await t.scrollUntilVisible(find.text('在这个浏览器里保存连接'), 200, scrollable: find.byType(Scrollable).first);
    bool kept() => t.widget<Checkbox>(find.byType(Checkbox)).value!;
    expect(kept(), isTrue);
    await t.enterText(find.byType(TextField), 'tenon://pair?v=0');
    await t.pumpAndSettle();
    Future<void> submit() async {
      await t.ensureVisible(find.text('确认配对'));
      await t.tap(find.text('确认配对'));
      await t.pumpAndSettle();
    }

    await submit();
    expect(find.textContaining('能用这个浏览器的人都能操作你的电脑'), findsOneWidget);
    // 点外面就是不配对。
    await t.tapAt(const Offset(195, 20));
    await t.pumpAndSettle();
    expect(find.textContaining('无法识别这份邀请'), findsNothing);
    expect(kept(), isTrue);

    await submit();
    await t.tap(find.text('不保存'));
    await t.pumpAndSettle();
    expect(find.textContaining('无法识别这份邀请'), findsOneWidget);
    expect(kept(), isFalse);

    // 取消勾选后不再弹框。
    await submit();
    expect(find.text('保存并配对'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('安卓浏览器显示安卓的添加步骤', (t) async {
    await open(t);
    expect(find.text('选“安装应用”或“添加到主屏幕”'), findsOneWidget);
    expect(find.textContaining('Safari'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
