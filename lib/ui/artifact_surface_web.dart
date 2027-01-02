import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../state/artifact_files.dart';

const _sandbox = 'https://sandbox.tenon.fans';

class ArtifactSurface {
  ArtifactSurface(
    this.openId,
    this.entry,
    this.read,
    this.failed, {
    this.desktop = false,
    required ValueChanged<double> onScroll,
    required VoidCallback onLoaded,
  });

  /// 跨域的 iframe 不报告滚动，也不理会网页的视口，所以顶栏常驻，不提供桌面视图。
  static const native = false;

  final String openId;
  final String entry;
  final Future<ArtifactFile> Function(String) read;
  final VoidCallback failed;
  final bool desktop;
  web.HTMLIFrameElement? _frame;
  late final _listener = _onMessage.toJS;
  Timer? _timeout;

  Future<Widget> build() async {
    web.window.addEventListener('message', _listener);
    _timeout = Timer(const Duration(seconds: 30), failed);
    return HtmlElementView.fromTagName(
      tagName: 'iframe',
      onElementCreated: (element) {
        _frame = element as web.HTMLIFrameElement
          ..setAttribute('sandbox', 'allow-scripts allow-same-origin')
          ..style.border = '0'
          ..style.width = '100%'
          ..style.height = '100%'
          ..src = '$_sandbox/?host=${Uri.encodeComponent(web.window.location.origin)}';
      },
    );
  }

  void _onMessage(web.MessageEvent event) {
    final source = _frame?.contentWindow;
    if (event.origin != _sandbox || source == null || !event.source.strictEquals(source).toDart) return;
    final message = event.data.dartify();
    if (message is! Map) return;
    switch (message['type']) {
      case 'loader:ready':
        source.postMessage({'type': 'host:open', 'openId': openId, 'entry': entry}.jsify(), _sandbox.toJS);
      case 'loader:file-request':
        final id = message['reqId'];
        if (id is! String && id is! int) return;
        final path = artifactRequestPath(openId, message['openId'], message['path'] ?? message['relPath']);
        unawaited(_respond(id, path));
      case 'loader:error':
        failed();
    }
  }

  Future<void> _respond(Object id, String? path) async {
    final reply = {'type': 'host:file-response', 'reqId': id};
    if (path != null) {
      if (path == entry) _timeout?.cancel();
      try {
        final file = await read(path);
        if (_frame == null) return;
        // transfer 会分离缓冲区。只转交副本，缓存中的原件仍可复用。
        final body = Uint8List.fromList(file.bytes).buffer.toJS;
        _frame!.contentWindow?.postMessage(
          {...reply, 'ok': true, 'contentType': file.mimeType, 'body': body}.jsify(),
          _sandbox.toJS,
          <JSObject>[body].toJS,
        );
        return;
      } on Exception {
        // 资源缺失只回 404，入口读取失败由运行页提示。
      }
    }
    _frame?.contentWindow?.postMessage(
      {...reply, 'ok': false, 'status': path == null ? 403 : 404}.jsify(),
      _sandbox.toJS,
    );
  }

  Future<double?> contentHeight() async => null;

  void dispose() {
    _timeout?.cancel();
    web.window.removeEventListener('message', _listener);
    _frame = null;
  }
}
