import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/home_page.dart';
import 'package:tenon_mobile/ui/scan_invite.dart';
import 'package:tenon_protocol/tenon_protocol.dart' show HostRoutes;

import 'fake_desk.dart';
import 'fake_relay.dart';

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
    expect(t.widget<SnackBar>(find.byType(SnackBar)).persist, isFalse);
    expect(find.byType(ScanInvitePage), findsNothing);
    await t.waitFor(() => !camera.frames.hasListener);
    expect(desk.host.pairings, 1);
    final update = desk.send;
    var networks = ['wifi'];
    const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => networks);
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await t.tapOn(find.text('外出连接'));
    await t.tapOn(find.text('测试外出连接'));
    await t.show(find.textContaining('目前还无法确认外出后能否连通'));
    await t.tapOn(find.text('设置 Tailscale'));
    expect(find.text('在手机或平板安装'), findsOneWidget);
    await t.ensureVisible(find.text('验证 Tailscale'));
    await t.pump();
    await t.tapOn(find.text('验证 Tailscale'));
    await t.show(find.textContaining('还没通过 Tailscale 连上电脑'));
    final relay = (await t.runAsync(() => FakeRelay.start()))!..upstream = desk.host.address;
    addTearDown(() => t.runAsync(relay.close));
    update(HostRoutes(addresses: [desk.host.address], tailscaleAddress: desk.host.address, relay: relay.route));
    await t.show(find.textContaining('已通过 Tailscale 地址验证连接'));
    await t.tapOn(find.text('我已换网，重新测试'));
    await t.show(find.textContaining('已在其他网络通过 Tailscale 连上电脑'));
    networks = ['mobile'];
    await t.tapOn(find.text('测试外出连接'));
    await t.show(find.textContaining('已在其他网络通过 Tailscale 连上电脑'));
    // 两条都可用且 Tailscale 教程仍展开时，切网返回也只复测刚选的中继。
    await t.ensureVisible(find.text('高级连接选项'));
    await t.pump();
    await t.tapOn(find.text('高级连接选项'));
    await t.ensureVisible(find.text('验证自建中继'));
    await t.pump();
    await t.tapOn(find.text('验证自建中继'));
    await t.show(find.textContaining('已在其他网络通过自建中继连上电脑'));
    final probes = relay.clients;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.waitFor(() => relay.clients > probes);
    await t.show(find.textContaining('已在其他网络通过自建中继连上电脑'));
    expect(computers.all.single.live, isTrue);
    expect(desk.host.pairings, 1);
    await t.tapOn(find.byTooltip('返回'));
    // 先让真实 WebSocket 完成关闭握手，再退出组件测试的虚拟时钟。
    computers.pause();
    await t.runAsync(() async {
      await Future.wait(desk.host.sockets.map((socket) => socket.close()));
    });
    await t.waitFor(() => !computers.all.single.live);
  });

  testWidgets('平板扫到普通网址只提示无效，不回显内容或访问网址', (t) async {
    final computers = await open(t, tablet: true);
    expect(find.text('配对后，这台设备可以'), findsOneWidget);
    await t.tapOn(find.text('扫码添加'));
    expect(find.textContaining('请对准电脑上'), findsOneWidget);
    camera.send('https://example.invalid/irrelevant');
    await t.pumpAndSettle();
    expect(computers.all, isEmpty);
    expect(find.textContaining('无法识别这份邀请'), findsOneWidget);
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
  });
  testWidgets('仅能粘贴的平台不引导用户扫码', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await open(t);
      expect(find.textContaining('扫码'), findsNothing);
      expect(find.text('粘贴邀请链接'), findsOneWidget);
      expect(camera.starts, 0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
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
      expect(find.textContaining('请对准电脑上'), findsNothing);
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
