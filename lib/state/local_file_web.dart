import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// 存在浏览器的 Cache Storage 里，和离线缓存分开，更新版本时不清。
Future<web.Cache> _files() => web.window.caches.open('files').toDart;

JSAny _key(String name) => '/files/$name'.toJS;

Future<Uint8List?> readLocal(String name) async {
  final saved = await (await _files()).match(_key(name)).toDart;
  return saved == null ? null : (await saved.arrayBuffer().toDart).toDart.asUint8List();
}

Future<void> writeLocal(String name, Uint8List bytes) async =>
    (await _files()).put(_key(name), web.Response(bytes.toJS)).toDart;

Future<void> deleteLocal(String name) async => (await _files()).delete(_key(name)).toDart;
