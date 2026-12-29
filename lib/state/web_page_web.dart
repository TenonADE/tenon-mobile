import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:web/web.dart' as web;

/// 启动前的准备：识别二维码的库和等宽字体都从自己的服务器取。
///
/// 网页里没有系统的等宽字体，不加载时代码和改动对不齐。取不到就用普通字体。
Future<void> prepareWebPage() async {
  // 只在浏览器不能自己识别二维码时加载，例如 Safari。
  MobileScannerPlatform.instance.setBarcodeLibraryScriptUrl('scan/reader.js');
  try {
    final font = await http.readBytes(Uri.base.resolve('fonts/mono.woff2'));
    await (FontLoader('monospace')..addFont(Future.value(ByteData.sublistView(font)))).load();
  } on http.ClientException {
    return;
  }
}

/// 在手机或平板的浏览器里打开，不是从主屏幕打开的。
bool get opensInMobileTab =>
    (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android) &&
    !web.window.matchMedia('(display-mode: standalone)').matches;

/// HTTPS 页面不允许连 `ws://` 地址，只能走中继和 WebRTC。
final canDialLan = web.window.location.protocol != 'https:';

/// 同一浏览器的其他标签页改了保存的内容。
void onSavedElsewhere(void Function() changed) =>
    web.window.addEventListener('storage', ((web.Event _) => changed()).toJS);

void reloadPage() => web.window.location.reload();

/// 系统状态栏和底部导航条的底色跟着 App 的深浅。
///
/// 引擎会另外追加一个 theme-color，浏览器只认最前面的，也就是 index.html 里的这两个。
void setPageColor(Color color) {
  final css = '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  final metas = web.document.querySelectorAll('meta[name="theme-color"][media]');
  for (var i = 0; i < metas.length; i++) {
    (metas.item(i)! as web.HTMLMetaElement).content = css;
  }
  (web.document.documentElement! as web.HTMLElement).style.backgroundColor = css;
  web.document.body!.style.backgroundColor = css;
}
