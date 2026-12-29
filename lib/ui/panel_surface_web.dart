import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// Flutter Web 验证用。不给 iframe 同源权限，页面看不到宿主的身份和配对数据。
class PanelSurface {
  PanelSurface(this.receive, this.failed);
  PanelSurface.usage(this.receive, this.failed);

  final void Function(Map<String, Object?>) receive;
  final VoidCallback failed;
  web.HTMLIFrameElement? _frame;
  late final _listener = _onMessage.toJS;

  void _onMessage(web.MessageEvent event) {
    final source = _frame?.contentWindow;
    // Dart 的 == 会在 WindowProxy 上读运行时字段，跨源沙箱只允许 JS 身份比较。
    if (source == null || !event.source.strictEquals(source).toDart || !event.data.isA<JSString>()) return;
    try {
      if (jsonDecode((event.data as JSString).toDart) case final Map<String, Object?> data) receive(data);
    } on FormatException {
      return;
    }
  }

  Future<Widget> build(String html) async {
    web.window.addEventListener('message', _listener);
    return HtmlElementView.fromTagName(
      tagName: 'iframe',
      onElementCreated: (element) {
        _frame = element as web.HTMLIFrameElement
          ..setAttribute('sandbox', 'allow-scripts')
          ..style.border = '0'
          ..style.width = '100%'
          ..style.height = '100%'
          ..srcdoc = html.toJS;
      },
    );
  }

  void post(Map<String, Object?> message) {
    _frame?.contentWindow?.postMessage(jsonEncode(message).toJS, '*'.toJS);
  }

  void dispose() {
    web.window.removeEventListener('message', _listener);
    _frame = null;
  }
}
