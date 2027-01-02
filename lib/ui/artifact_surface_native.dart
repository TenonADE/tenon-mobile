import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../state/artifact_files.dart';

class ArtifactSurface {
  ArtifactSurface(
    this.openId,
    this.entry,
    this.read,
    this.failed, {
    this.desktop = false,
    required this.onScroll,
    required this.onLoaded,
  });

  /// 能取到滚动位置，也能按桌面宽度排版。
  static const native = true;

  final String openId;
  final String entry;
  final Future<ArtifactFile> Function(String) read;
  final VoidCallback failed;
  final bool desktop;

  /// 离页面开头多远，单位是物理像素。
  final ValueChanged<double> onScroll;
  final VoidCallback onLoaded;
  AndroidWebViewController? _view;
  static const _bridge = MethodChannel('ade.tenon.mobile/artifact');
  late final _files = MethodChannel('ade.tenon.mobile/artifact/$openId');
  bool _disposed = false;

  Future<Widget> build() async {
    if (!Platform.isAndroid) throw ArtifactProblem.unsupported;
    final controller = WebViewController(onPermissionRequest: (request) => unawaited(request.deny()));
    final android = controller.platform as AndroidWebViewController;
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    // 不开这一项时，系统忽略网页视口里的宽度。双指缩放和隐藏缩放按钮是插件的默认设置。
    if (desktop) await android.setUseWideViewPort(true);
    await android.setOnScrollPositionChange((position) {
      if (!_disposed) onScroll(position.y);
    });
    if (_disposed) return const SizedBox.shrink();
    _files.setMethodCallHandler((call) async {
      if (_disposed) return null;
      if (call.method == 'failed') {
        failed();
        return null;
      }
      if (call.method == 'loaded') {
        onLoaded();
        return null;
      }
      if (call.method != 'read' || call.arguments is! Map) return null;
      final args = call.arguments as Map;
      final path = artifactRequestPath(openId, args['openId'], args['path']);
      if (path == null) return null;
      try {
        final file = await read(path);
        return _disposed ? null : {'mimeType': file.mimeType, 'bytes': file.bytes};
      } on Exception {
        return null;
      }
    });
    await _bridge.invokeMethod<void>('attach', {'id': android.webViewIdentifier, 'openId': openId});
    if (_disposed) return const SizedBox.shrink();
    await controller.loadRequest(
      Uri(scheme: 'https', host: 'tenon-artifact.local', pathSegments: ['__a', openId, ...entry.split('/')]),
    );
    _view = android;
    return WebViewWidget(controller: controller);
  }

  /// 网页内容按现在的缩放有多高，单位是逻辑像素，还没排好版时为 null。
  Future<double?> contentHeight() async {
    try {
      final height = await _view?.runJavaScriptReturningResult(
        '(document.scrollingElement || document.documentElement).scrollHeight * '
        '(window.visualViewport ? visualViewport.scale : 1)',
      );
      return _disposed || height is! num || height <= 0 ? null : height.toDouble();
    } on Exception {
      return null;
    }
  }

  void dispose() {
    _disposed = true;
    if (Platform.isAndroid) _files.setMethodCallHandler(null);
  }
}
