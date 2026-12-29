import 'dart:typed_data';

/// 网页版还不保存文件，刷新后就没有了。
Future<Uint8List?> readLocal(String name) async => null;

Future<void> writeLocal(String name, Uint8List bytes) async {}

Future<void> deleteLocal(String name) async {}
