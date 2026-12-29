import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/avatar_set.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AvatarSet all;
  setUp(() async => all = await AvatarSet.load(rootBundle));

  test('登记了清单里每个形象的每个图层', () async {
    expect(all.figures, hasLength(24));
    for (final figure in all.figures) {
      for (final layer in all.layers) {
        expect((await rootBundle.load(figure.asset(layer))).lengthInBytes, greaterThan(0));
      }
    }
  });

  test('名字不认识时用第一个形象，底色不认识时用形象默认的，按浅色和深色取值', () {
    expect(all.figure(null).name, 'peak');
    expect(all.figure('someone-new').name, 'peak');
    final clover = all.figure('clover');
    expect(all.background(clover, null, Brightness.light), const Color(0xffffe2d3));
    expect(all.background(clover, 'no-such', Brightness.dark), const Color(0xff623f3c));
    expect(all.background(clover, 'mint', Brightness.light), const Color(0xffd6f3ea));
  });

  test('动作和清单的数值一致：先缩放、再旋转、再平移，眼睛随身体动', () {
    // 边长 100，头几项取自清单。
    final peak = all.figure('peak');
    Offset move(Matrix4 pose, Offset point) => MatrixUtils.transformPoint(pose, point);
    const pivot = Offset(50, 88.671875);

    final [body, eyes, pupils] = all.pose(peak, AvatarMood.working, 0.095, 100);
    expect(move(body, pivot), offsetMoreOrLessEquals(pivot + const Offset(0, 2.6)));
    // 顺时针转，中心上方的点往右；纵向压扁。
    final top = move(body, const Offset(50, 0));
    expect(top.dx, greaterThan(52));
    expect(top.dy, greaterThan(2.6 + 88.67 * 0.04));
    expect(eyes, body);
    expect(pupils, body);

    // 视线移到最左，身体在静止的一段。
    final looking = all.pose(peak, AvatarMood.working, 0.5, 100);
    expect(move(looking[1], pivot), offsetMoreOrLessEquals(pivot));
    expect(move(looking[2], pivot), offsetMoreOrLessEquals(pivot - const Offset(5.078125, 0)));

    // 向上跳的高度乘形象的 jumpScale。
    final jump = all.pose(peak, AvatarMood.needs, 0.069, 100).first;
    expect(move(jump, pivot), offsetMoreOrLessEquals(pivot - const Offset(0, 6.6)));
    final kite = all.figure('kite');
    final lower = all.pose(kite, AvatarMood.needs, 0.069, 100).first;
    expect(move(lower, kite.pivot * 100).dy, moreOrLessEquals(kite.pivot.dy * 100 - 6.6 * 0.78));

    // 落地后眨眼，以眼睛中心压扁。
    final [still, blink] = all.pose(peak, AvatarMood.needs, 0.247, 100);
    expect(still, Matrix4.identity());
    final eye = peak.eyes * 100;
    expect(move(blink, eye), offsetMoreOrLessEquals(eye));
    expect(move(blink, eye + const Offset(3, 10)), offsetMoreOrLessEquals(eye + const Offset(3, 0.85)));

    // 出错先向左晃。
    expect(move(all.pose(peak, AvatarMood.error, 0.22, 100).first, const Offset(50, 0)).dx, lessThan(50));
    for (final mood in AvatarMood.values) {
      for (final progress in [0.0, 1.0]) {
        expect(all.pose(peak, mood, progress, 100), everyElement(Matrix4.identity()), reason: '$mood $progress');
      }
    }
  });
}
