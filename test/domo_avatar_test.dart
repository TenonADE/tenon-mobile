import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/state/appearance.dart';
import 'package:tenon_mobile/ui/avatar_set.dart';
import 'package:tenon_mobile/ui/domo_avatar.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

/// 1×1 的 PNG。
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AvatarSet all;
  setUp(() async => all = await AvatarSet.load(rootBundle));

  Widget host(Widget child, {bool still = false}) => MaterialApp(
    theme: themeOf(Brightness.light, TenonColors.light, const TenonSizes(TextStep.standard)),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: Center(child: child),
    ),
  );
  Widget avatar(AvatarMood mood, {String id = 'a', String? name = 'peak', String? color, Uint8List? image, Key? key}) =>
      DomoAvatar(
        name == null ? null : BuiltinIcon(name: name, color: color),
        key: key,
        id: id,
        mood: mood,
        image: image,
      );
  Finder layer(String name) => find.byWidgetPredicate((widget) {
    if (widget is! Image) return false;
    final ImageProvider(:runtimeType) = widget.image;
    return runtimeType == ResizeImage && '${(widget.image as ResizeImage).imageProvider}'.contains('/$name.webp');
  });

  /// 图层现在画在哪里，随动作变。
  Rect at(WidgetTester tester, String name, {int index = 0}) => tester.getRect(layer(name).at(index));
  Color background(WidgetTester tester) => tester
      .widget<ColoredBox>(find.descendant(of: find.byType(DomoAvatar), matching: find.byType(ColoredBox)).first)
      .color;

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

  testWidgets('底色不动，身体和瞳孔动；闲置静止', (tester) async {
    await tester.pumpWidget(host(avatar(AvatarMood.working)));
    final frame = tester.getRect(find.byType(DomoAvatar));
    final bodies = <Rect>{};
    final looks = <double>{};
    for (var i = 0; i < 38; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      bodies.add(at(tester, 'body'));
      looks.add(at(tester, 'working-pupils').center.dx - at(tester, 'working-eyes').center.dx);
      expect(tester.getRect(find.byType(DomoAvatar)), frame);
    }
    expect(bodies.length, greaterThan(10));
    expect(looks.length, greaterThan(10));

    await tester.pumpWidget(host(avatar(AvatarMood.idle)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(at(tester, 'body'), frame);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('几个头像错开相位，重建后接着动，不重新起跳', (tester) async {
    Widget row(List<String> ids) => host(
      Row(
        children: [for (final id in ids) avatar(AvatarMood.working, id: id, key: ValueKey('${ids.length}$id'))],
      ),
    );
    await tester.pumpWidget(row(['a', 'b']));
    await tester.pump(const Duration(milliseconds: 300));
    double tilt(int index) => at(tester, 'body', index: index).width;
    expect([
      for (var i = 0; i < 20; i++) ...[
        await tester.pump(const Duration(milliseconds: 100)).then((_) => tilt(0) == tilt(1)),
      ],
    ], contains(false));
    // 换了 key 的全新一份，同一时刻的位置不变。
    final (a, b) = (at(tester, 'body', index: 0).size, at(tester, 'body', index: 1).size);
    await tester.pumpWidget(row(['c', 'b', 'a']));
    expect(at(tester, 'body', index: 2).size, a);
    expect(at(tester, 'body', index: 1).size, b);
  });

  testWidgets('减少动态效果时全部静止', (tester) async {
    await tester.pumpWidget(host(avatar(AvatarMood.idle), still: true));
    final rest = at(tester, 'body');
    for (final mood in [AvatarMood.working, AvatarMood.needs, AvatarMood.error]) {
      await tester.pumpWidget(host(avatar(mood), still: true));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 70));
        expect(at(tester, 'body'), rest, reason: '$mood');
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
  });

  testWidgets('只在进入出错状态时晃一次，一出现就出错的不晃', (tester) async {
    await tester.pumpWidget(host(avatar(AvatarMood.error)));
    final rest = at(tester, 'body');
    await tester.pump(const Duration(milliseconds: 80));
    expect(at(tester, 'body'), rest);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(host(avatar(AvatarMood.idle)));
    await tester.pumpWidget(host(avatar(AvatarMood.error)));
    await tester.pump(const Duration(milliseconds: 80));
    expect(at(tester, 'body'), isNot(rest));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 100));
    expect(at(tester, 'body'), rest);
    expect(tester.binding.hasScheduledFrame, isFalse);
    // 只是刷新，不再晃。
    await tester.pumpWidget(host(avatar(AvatarMood.error, color: 'mint')));
    await tester.pump(const Duration(milliseconds: 80));
    expect(at(tester, 'body'), rest);
  });

  testWidgets('滚出屏幕、切到别的页签和进后台时停下，回来接着动', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    Widget page({required bool shown}) => host(
      TickerMode(
        enabled: shown,
        child: ListView(
          controller: scroll,
          children: [
            Align(child: avatar(AvatarMood.working)),
            const SizedBox(height: 3000),
          ],
        ),
      ),
    );
    Future<bool> moving() async {
      final seen = <Rect>{};
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        seen.add(at(tester, 'body').shift(Offset(0, scroll.offset)));
      }
      return seen.length > 5;
    }

    await tester.pumpWidget(page(shown: true));
    expect(await moving(), isTrue);

    // 刚滚出去，仍在列表的缓存范围里。
    scroll.jumpTo(100);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.byType(DomoAvatar, skipOffstage: false), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    scroll.jumpTo(0);
    await tester.pump();
    expect(await moving(), isTrue);

    await tester.pumpWidget(page(shown: false));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pumpWidget(page(shown: true));
    expect(await moving(), isTrue);

    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.hasScheduledFrame, isFalse);
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(await moving(), isTrue);
  });

  testWidgets('上传的图片不动，用角上的点表示状态；读不出来时显示默认形象', (tester) async {
    Finder dot(Color color) => find.byWidgetPredicate(
      (widget) => widget is Container && (widget.decoration as BoxDecoration?)?.color == color,
    );
    Future<void> decode() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }

    const colors = TenonColors.light;
    await tester.pumpWidget(host(avatar(AvatarMood.needs, name: null, image: _png)));
    // 还没解码出来。
    expect(layer('needs'), findsOneWidget);
    await decode();
    expect(layer('needs'), findsNothing);
    expect(dot(colors.waitingDot), findsOneWidget);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pumpWidget(host(avatar(AvatarMood.working, name: null, image: _png)));
    expect(dot(colors.running), findsOneWidget);
    await tester.pumpWidget(host(avatar(AvatarMood.error, name: null, image: _png)));
    expect(dot(colors.error), findsOneWidget);
    await tester.pumpWidget(host(avatar(AvatarMood.idle, name: null, image: _png)));
    for (final color in [colors.waitingDot, colors.running, colors.error]) {
      expect(dot(color), findsNothing);
    }

    await tester.pumpWidget(host(avatar(AvatarMood.idle, name: null, image: Uint8List.fromList([1, 2, 3]))));
    await decode();
    expect(layer('idle'), findsOneWidget);
    expect(background(tester), const Color(0xffd1e4ff));
  });
}
