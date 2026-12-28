import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/ui/line_icon.dart';

export 'package:tenon_mobile/ui/line_icon.dart';

/// 画着 [icon] 的线条图标。
Finder findLine(LineIconData icon) => find.byWidgetPredicate((widget) => widget is LineIcon && widget.icon == icon);
