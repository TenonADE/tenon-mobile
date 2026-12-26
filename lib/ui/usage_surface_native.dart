import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 只加载随 App 提供的 HTML。导航、设备权限和页面能访问的网络分别由这里和资源内的 CSP 限制。
class UsageSurface {
  UsageSurface(this.receive, this.failed);

  final void Function(Map<String, Object?>) receive;
  final VoidCallback failed;
  late final _controller = WebViewController(onPermissionRequest: (request) => unawaited(request.deny()));
  bool _disposed = false;
  bool _inflate = false;

  Future<Widget> build(String html, Color background) async {
    await _controller.setBackgroundColor(background);
    await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) => request.url == 'about:blank' || request.url.startsWith('data:text/html')
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onWebResourceError: (error) {
          if (error.isForMainFrame == true && !_disposed) failed();
        },
      ),
    );
    if (_disposed) return const SizedBox.shrink();
    await _controller.addJavaScriptChannel(
      'TenonUsage',
      onMessageReceived: (message) {
        if (_disposed) return;
        final data = jsonDecode(message.message) as Map<String, Object?>;
        if (data['type'] == 'loaded') _inflate = data['inflate'] == true;
        receive(data);
      },
    );
    await _controller.loadHtmlString(html);
    return WebViewWidget(controller: _controller);
  }

  void post(Map<String, Object?> message) {
    if (_disposed) return;
    // 旧版 WebKit 没有 DecompressionStream，仍按原批次交付，处理完再补额度。
    if (message['payload'] case {'type': 'batch', 'data': final String data, 'id': final int id} when _inflate) {
      try {
        final rows = utf8.decode(gzip.decode(base64Decode(data)));
        message = {
          ...message,
          'payload': {'type': 'batch', 'id': id, 'plain': true, 'data': rows},
        };
      } on FormatException {
        message = {
          ...message,
          'payload': {'type': 'error', 'id': id},
        };
      }
    }
    unawaited(
      _controller.runJavaScript('window.usageReceive(${jsonEncode(message)})').catchError((Object error) {
        if (!_disposed) failed();
      }),
    );
  }

  void dispose() {
    _disposed = true;
  }
}
