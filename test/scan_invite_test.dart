import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/home_page.dart';
import 'package:tenon_mobile/ui/scan_invite.dart';

import 'fake_desk.dart';

class Camera extends MobileScannerPlatform {
  final frames = StreamController<BarcodeCapture>.broadcast();
  int starts = 0;
  MobileScannerErrorCode? failure;

  @override
  Stream<BarcodeCapture?> get barcodesStream => frames.stream;
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async {
    starts++;
    if (failure case final error?) throw MobileScannerException(errorCode: error);
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.unavailable,
      size: Size(720, 1280),
      numberOfCameras: 1,
    );
  }

  @override
  Widget buildCameraView() => const SizedBox.expand();
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}

  void send(String value) {
    frames.add(
      BarcodeCapture(
        barcodes: [Barcode(format: BarcodeFormat.qrCode, rawValue: value)],
      ),
    );
  }
}

void main() {
  late Camera camera;
  Future<Computers> open(WidgetTester t, {bool tablet = false}) async {
    t.usePhone();
    if (tablet) t.view.physicalSize = const Size(834 * 3, 1194 * 3);
    useRealNetwork();
    final original = MobileScannerPlatform.instance;
    MobileScannerPlatform.instance = camera = Camera();
    final computers = await t.pairWith([]);
    await t.pumpWidget(TenonApp(computers));
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      computers.dispose();
      MobileScannerPlatform.instance = original;
      await camera.frames.close();
    });
    expect(camera.starts, 0);
    return computers;
  }

  testWidgets('扫码只启动一次相机，两帧相同邀请只配对一次，成功后不保留扫描页', (t) async {
    final computers = await open(t);
    final desk = (await t.runAsync(() => FakeDesk.start()))!;
    addTearDown(() => t.runAsync(desk.host.close));
    await t.tapOn(find.text('扫码添加'));
    expect(camera.starts, 1);
    final invite = desk.host.link();
    camera
      ..send(invite)
      ..send(invite);
    await t.waitFor(() => computers.all.length == 1 && computers.all.single.live);
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(ScanInvitePage), findsNothing);
    await t.waitFor(() => !camera.frames.hasListener);
    expect(desk.host.pairings, 1);
    // 先让真实 WebSocket 完成关闭握手，再退出组件测试的虚拟时钟。
    computers.pause();
    await t.runAsync(() async {
      await desk.host.sockets.last.close();
    });
    await t.waitFor(() => !computers.all.single.live);
  });

  testWidgets('平板扫到普通网址只提示无效，不回显内容或访问网址', (t) async {
    final computers = await open(t, tablet: true);
    await t.tapOn(find.text('扫码添加'));
    camera.send('https://example.invalid/irrelevant');
    await t.pumpAndSettle();
    expect(computers.all, isEmpty);
    expect(find.textContaining('无法识别这份邀请'), findsOneWidget);
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
  });
  for (final error in [MobileScannerErrorCode.permissionDenied, MobileScannerErrorCode.unsupported]) {
    testWidgets('相机不可用仍能回到粘贴并提交 $error', (t) async {
      final computers = await open(t);
      camera.failure = error;
      await t.tapOn(find.text('扫码添加'));
      await t.pumpAndSettle();
      expect(
        find.textContaining(error == MobileScannerErrorCode.permissionDenied ? '相机权限未开启' : '没有可用相机'),
        findsOneWidget,
      );
      await t.tapOn(find.text('粘贴邀请链接'));
      await t.enterText(find.byType(TextField), 'not-a-link');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      await t.ensureVisible(find.text('确认配对'));
      await t.tapOn(find.text('确认配对'));
      expect(find.textContaining('无法识别这份邀请'), findsOneWidget);
      expect(camera.starts, 1);
      expect(computers.all, isEmpty);
    });
  }
}
