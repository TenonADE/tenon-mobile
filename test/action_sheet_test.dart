import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/ui/action_sheet.dart';
import 'package:tenon_mobile/ui/theme.dart';

void main() {
  testWidgets('窄屏大字时提醒日期换行，点时间也能选择', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: themeOf(Brightness.light, TenonColors.light, const TenonSizes(TextStep.standard)),
        home: const Scaffold(),
      ),
    );

    var selected = false;
    const time = '12月31日 09:00';
    showActionSheet(tester.element(find.byType(Scaffold)), '稍后提醒', [
      SheetItem('下周一', note: time, onTap: () => selected = true),
    ]);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text(time)).dy, greaterThan(tester.getTopLeft(find.text('下周一')).dy));
    await tester.tap(find.text(time));
    await tester.pumpAndSettle();
    expect(selected, isTrue);
  });
}
