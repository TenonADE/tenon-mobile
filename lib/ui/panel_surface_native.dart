import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 只加载随 App 提供的 HTML。导航、设备权限和页面能访问的网络分别由这里和资源内的 CSP 限制。
class PanelSurface {
  PanelSurface(this.receive, this.failed) : _usage = false;
  PanelSurface.usage(this.receive, this.failed) : _usage = true;

  final bool _usage;

  final void Function(Map<String, Object?>) receive;
  final VoidCallback failed;
  late final _controller = WebViewController(onPermissionRequest: (request) => unawaited(request.deny()));
  bool _disposed = false;
  bool _inflate = false;
  bool _loaded = false;

  Future<Widget> build(String html) async {
    await _controller.setBackgroundColor(const Color(0x00000000));
    await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) =>
            !_loaded && (request.url == 'about:blank' || request.url.startsWith('data:text/html'))
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && !_disposed) failed();
        },
      ),
    );
    if (_disposed) return const SizedBox.shrink();
    await _controller.addJavaScriptChannel(
      _usage ? 'TenonUsage' : 'TenonPanel',
      onMessageReceived: (message) {
        if (_disposed) return;
        try {
          if (jsonDecode(message.message) case final Map<String, Object?> data) {
            if (data['type'] == 'loaded') {
              _loaded = true;
              _inflate = _usage && data['inflate'] == true;
            }
            receive(data);
          }
        } on FormatException {
          return;
        }
      },
    );
    await _controller.loadHtmlString(html);
    // WebView 聚焦时，终端等面板要自己处理 Ctrl+[ 等组合键。
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, _) => KeyEventResult.skipRemainingHandlers,
      child: WebViewWidget(controller: _controller),
    );
  }

  void post(Map<String, Object?> message) {
    if (_disposed) return;
    // 旧版 WebKit 没有 DecompressionStream，仍按原批次交付，处理完再补额度。
    if (message['payload'] case {'type': 'batch', 'data': final String data, 'id': final int id} when _inflate) {
      try {
        final more = (message['payload'] as Map)['more'] as List<String>?;
        String unpack(String value) => utf8.decode(gzip.decode(base64Decode(value)));
        message = {
          ...message,
          'payload': {
            'type': 'batch',
            'id': id,
            'plain': true,
            'data': unpack(data),
            'more': ?more?.map(unpack).toList(),
          },
        };
      } on FormatException {
        message = {
          ...message,
          'payload': {'type': 'error', 'id': id},
        };
      }
    }
    final receiver = _usage ? 'usageReceive' : 'panelReceive';
    unawaited(
      _controller.runJavaScript('window.$receiver(${jsonEncode(message)})').catchError((Object error) {
        if (!_disposed) failed();
      }),
    );
  }

  void dispose() {
    _disposed = true;
  }
}
