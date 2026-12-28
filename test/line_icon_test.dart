import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'line_icons.dart';

void main() {
  /// 画出来的图标，画布上有哪些路径。
  Future<RenderObject> draw(WidgetTester tester, Widget icon) async {
    await tester.pumpWidget(Center(child: icon));
    return tester.renderObject(find.descendant(of: find.byType(LineIcon), matching: find.byType(CustomPaint)));
  }

  testWidgets('线宽随尺寸变化，不跟着图标等比缩放', (tester) async {
    for (final (size, width) in [(12.0, 1.2), (16.0, 1.4), (20.0, 1.6)]) {
      final scale = size / 24;
      expect(
        await draw(tester, LineIcon(LineIcons.check, size: size)),
        // 画布缩放过，乘回来才是屏幕上的线宽。
        paints..something(
          (method, arguments) =>
              method == #drawPath && ((arguments[1] as Paint).strokeWidth * scale - width).abs() < 0.001,
        ),
      );
    }
  });

  testWidgets('尺寸和颜色默认跟随 IconTheme，选中时多一层淡底', (tester) async {
    const color = Color(0xff336699);
    final icon = await draw(
      tester,
      const IconTheme(
        data: IconThemeData(size: 30, color: color),
        child: LineIcon(LineIcons.tray, selected: true),
      ),
    );
    expect(tester.getSize(find.byType(LineIcon)), const Size.square(30));
    expect(
      icon,
      paints
        ..path(
          color: color.withValues(alpha: LineIconData.toneOpacity),
          style: PaintingStyle.fill,
        )
        ..path(color: color, style: PaintingStyle.stroke),
    );
  });
}
