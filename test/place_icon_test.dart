import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/ui/place_icon.dart';
import 'package:tenon_mobile/ui/project_face.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget child, {TextStep step = TextStep.standard}) async {
    await tester.pumpWidget(
      MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: themeOf(Brightness.light, TenonColors.light, TenonSizes(step)),
        home: Center(child: child),
      ),
    );
    // 图片在测试时钟之外解码。
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
  }

  /// 画出来的彩色图标，读不到图片的不算。
  List<String> shown(WidgetTester tester) => [
    for (final object in tester.widgetList<ObjectImage>(find.byType(ObjectImage)))
      if (tester
          .widgetList<RawImage>(find.descendant(of: find.byWidget(object), matching: find.byType(RawImage)))
          .any((raw) => raw.image != null))
        object.name,
  ];

  test('以前能选的图标名都有图片', () {
    const names = [
      ...['code', 'terminal', 'globe', 'phone', 'desktop', 'server', 'database', 'cube', 'cloud', 'chart', 'shield'],
      ...['wrench', 'book', 'document', 'palette', 'camera', 'music', 'game', 'shop', 'flask', 'lightbulb', 'rocket'],
      ...['heart', 'house', 'laptop', 'mini-pc'],
    ];
    for (final name in names) {
      expect(File(ObjectIcons.asset(name)).existsSync(), isTrue, reason: name);
    }
  });

  testWidgets('存过颜色的图标照常显示，按画出来的大小解码，占位不变', (tester) async {
    await show(
      tester,
      const PlaceIcon(
        BuiltinIcon(name: 'rocket', color: 'red'),
        fallback: 'folder',
        size: 18,
      ),
    );
    expect(shown(tester), ['rocket']);
    expect(tester.getSize(find.byType(PlaceIcon)), const Size.square(18));
    expect(tester.getSize(find.byType(RawImage)), const Size.square(20));
    expect(tester.widget<RawImage>(find.byType(RawImage)).image!.width, 60);
  });

  testWidgets('画出来的大小随字号换档，在占位里居中，大于和小于占位都一样', (tester) async {
    for (final (step, side) in [(TextStep.small, 18.0), (TextStep.standard, 20.0), (TextStep.large, 22.0)]) {
      for (final slot in [16.0, 24.0]) {
        for (final icon in [null, const EmojiIcon(emoji: '🦊')]) {
          await show(
            tester,
            PlaceIcon(icon, fallback: 'folder', size: slot),
            step: step,
          );
          final drawn = tester.getRect(icon == null ? find.byType(RawImage) : find.byType(FittedBox));
          expect(drawn.size, Size.square(side), reason: '$step $slot');
          expect(drawn.center, tester.getCenter(find.byType(PlaceIcon)));
          expect(tester.getSize(find.byType(PlaceIcon)), Size.square(slot));
        }
      }
    }
  });

  testWidgets('没选过和不认识的名字显示默认图标', (tester) async {
    await show(tester, const PlaceIcon(null, fallback: 'server', size: 20));
    expect(shown(tester), ['server']);
    await show(tester, const PlaceIcon(BuiltinIcon(name: 'gone'), fallback: 'server', size: 20));
    expect(shown(tester), ['gone', 'server']);
    const project = Project(id: 'p', deviceId: 'host', name: 'tenon', path: '/tenon');
    await show(tester, const ProjectIcon(project, image: null, open: false));
    expect(shown(tester), ['folder']);
    await show(tester, const ProjectIcon(project, image: null, open: true));
    expect(shown(tester), ['folder-open']);
  });

  testWidgets('头像里的彩色图标占 62%，不认识的显示字母', (tester) async {
    Project project(String icon) => Project(
      id: 'p',
      deviceId: 'host',
      name: 'tenon',
      path: '/tenon',
      color: 'pink',
      icon: BuiltinIcon(name: icon),
    );
    await show(tester, ProjectFace(project('rocket'), size: 50));
    expect(shown(tester), ['rocket']);
    expect(tester.getSize(find.byType(RawImage)), const Size.square(31));
    expect(find.text('Te'), findsNothing);
    await show(tester, ProjectFace(project('gone'), size: 50));
    expect(find.text('Te'), findsOneWidget);
  });
}
