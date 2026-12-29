import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/install_page.dart';
import 'package:tenon_mobile/ui/pair_page.dart';

import 'fake_desk.dart';

void main() {
  Future<Computers> open(WidgetTester t) async {
    t.usePhone();
    FlutterSecureStorage.setMockInitialValues({});
    final computers = (await t.runAsync(() => Computers.load(askToSave: true)))!;
    addTearDown(computers.dispose);
    await t.pumpWidget(TenonApp(computers, installFirst: true));
    await t.pumpAndSettle();
    return computers;
  }

  testWidgets('iPhone 浏览器先引导添加到主屏幕，跳过后才配对，默认不保存并写明风险', (t) async {
    await open(t);
    expect(find.byType(InstallPage), findsOneWidget);
    expect(find.text('选“添加到主屏幕”，再点“添加”'), findsOneWidget);
    expect(find.textContaining('约 7 天'), findsOneWidget);
    await t.tap(find.text('继续在浏览器里使用'));
    await t.pumpAndSettle();
    expect(find.byType(PairPage), findsOneWidget);
    await t.scrollUntilVisible(find.text('在这个浏览器里保存连接'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('不要在公用电脑上保存'), findsOneWidget);
    expect(t.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await t.tap(find.text('在这个浏览器里保存连接'));
    await t.pumpAndSettle();
    expect(t.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('安卓浏览器显示安卓的添加步骤', (t) async {
    await open(t);
    expect(find.text('选“安装应用”或“添加到主屏幕”'), findsOneWidget);
    expect(find.textContaining('Safari'), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
