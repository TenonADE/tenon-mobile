import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../state/artifact_files.dart';

class ArtifactSurface {
  ArtifactSurface(this.openId, this.entry, this.read, this.failed);

  final String openId;
  final String entry;
  final Future<ArtifactFile> Function(String) read;
  final VoidCallback failed;
  static const _bridge = MethodChannel('ade.tenon.mobile/artifact');
  late final _files = MethodChannel('ade.tenon.mobile/artifact/$openId');
  bool _disposed = false;

  Future<Widget> build() async {
    if (!Platform.isAndroid) throw ArtifactProblem.unsupported;
    final controller = WebViewController(onPermissionRequest: (request) => unawaited(request.deny()));
    final android = controller.platform as AndroidWebViewController;
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    if (_disposed) return const SizedBox.shrink();
    _files.setMethodCallHandler((call) async {
      if (_disposed) return null;
      if (call.method == 'failed') {
        failed();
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
    return WebViewWidget(controller: controller);
  }

  void dispose() {
    _disposed = true;
    if (Platform.isAndroid) _files.setMethodCallHandler(null);
  }
}
