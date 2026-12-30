import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui' as ui;
import 'dart:ui_web' as ui_web;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:web/web.dart' as web;

@JS('tenonTakeInvite')
external JSString? _takeInvite();

Stream<String> incomingInvites() async* {
  final invite = _takeInvite()?.toDart;
  if (invite != null) yield invite;
}

/// 启动前的准备：识别二维码的库和等宽字体都从自己的服务器取。
///
/// 网页里没有系统的等宽字体，不加载时代码和改动对不齐。取不到就用普通字体。
Future<void> prepareWebPage() async {
  // 返回手势改由 [setCanGoBack] 接管，不再往浏览器历史里放记录。
  if (_takesBack) ui_web.urlStrategy = null;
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

/// 安卓 Chrome 按浏览器历史返回时，会先滑出一张上一页的截图，和 App 自己的返回动画叠在一起。
/// 有 CloseWatcher 时返回手势直接交给页面，没有这一段。
final _takesBack =
    defaultTargetPlatform == TargetPlatform.android && globalContext.hasProperty('CloseWatcher'.toJS).toDart;

@JS('CloseWatcher')
extension type _CloseWatcher._(JSObject _) implements web.EventTarget {
  external _CloseWatcher();
  external void destroy();
}

_CloseWatcher? _back;

/// App 里还有没有能返回的一层。没有时返回手势归系统，退出 App。
void setCanGoBack(bool can) {
  if (!_takesBack || can == (_back != null)) return;
  if (!can) {
    _back!.destroy();
    _back = null;
    return;
  }
  _back = _CloseWatcher()
    ..addEventListener(
      'close',
      ((web.Event _) {
        // 每个只管一次返回，先换一个新的，退到最底层时会收到 false 再去掉。
        _back = null;
        setCanGoBack(true);
        ui.channelBuffers.push(
          SystemChannels.navigation.name,
          SystemChannels.navigation.codec.encodeMethodCall(const MethodCall('popRoute')),
          (_) {},
        );
      }).toJS,
    );
}
