import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

Future<File> _file(String name) async => File('${(await getApplicationCacheDirectory()).path}/$name');

Future<Uint8List?> readLocal(String name) async {
  final file = await _file(name);
  return await file.exists() ? file.readAsBytes() : null;
}

Future<void> writeLocal(String name, Uint8List bytes) async {
  final file = await _file(name);
  final temp = File('${file.path}.tmp');
  await temp.writeAsBytes(bytes, flush: true);
  await temp.rename(file.path);
}

Future<void> deleteLocal(String name) async {
  final file = await _file(name);
  for (final entry in [file, File('${file.path}.tmp')]) {
    if (await entry.exists()) await entry.delete();
  }
}
