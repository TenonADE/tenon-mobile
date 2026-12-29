import 'dart:convert';
import 'dart:ui';

import 'package:flutter/widgets.dart' show BuildContext, Focus, SizedBox, Widget;
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// 代替系统的 WebView，不渲染网页，记下 App 发给用量页的消息。
class FakeWebView extends WebViewPlatform {
  bool focus = false;
  final posts = <Map<String, Object?>>[];
  late void Function(JavaScriptMessage) _receive;

  /// 模拟网页发来一条消息。
  void send(Map<String, Object?> message) => _receive(JavaScriptMessage(message: jsonEncode(message)));

  @override
  PlatformWebViewController createPlatformWebViewController(PlatformWebViewControllerCreationParams params) =>
      _Controller(this, params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(PlatformNavigationDelegateCreationParams params) =>
      _Navigation(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(PlatformWebViewWidgetCreationParams params) => _View(params, focus);
}

class _Controller extends PlatformWebViewController {
  _Controller(this._web, super.params) : super.implementation();

  final FakeWebView _web;

  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async => _web._receive = params.onMessageReceived;

  @override
  Future<void> runJavaScript(String javaScript) async => _web.posts.add(
    jsonDecode(javaScript.substring(javaScript.indexOf('(') + 1, javaScript.length - 1)) as Map<String, Object?>,
  );

  @override
  Future<void> setOnPlatformPermissionRequest(void Function(PlatformWebViewPermissionRequest) onRequest) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}

  @override
  Future<void> setPlatformNavigationDelegate(PlatformNavigationDelegate handler) async {}

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {}
}

class _Navigation extends PlatformNavigationDelegate {
  _Navigation(super.params) : super.implementation();

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback onNavigationRequest) async {}

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback onWebResourceError) async {}
}

class _View extends PlatformWebViewWidget {
  _View(super.params, this.focus) : super.implementation();

  final bool focus;

  @override
  Widget build(BuildContext context) =>
      focus ? const Focus(autofocus: true, child: SizedBox.expand()) : const SizedBox.expand();
}
