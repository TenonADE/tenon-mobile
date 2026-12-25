import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// 只属于本 App 的目录里的文件，没有时返回 null。
Future<Uint8List?> readLocal(String name) async {
  final file = await _file(name);
  return await file.exists() ? file.readAsBytes() : null;
}

Future<void> writeLocal(String name, Uint8List bytes) async => (await _file(name)).writeAsBytes(bytes, flush: true);

Future<void> deleteLocal(String name) async {
  final file = await _file(name);
  if (await file.exists()) await file.delete();
}

Future<File> _file(String name) async => File('${(await getApplicationSupportDirectory()).path}/$name');
