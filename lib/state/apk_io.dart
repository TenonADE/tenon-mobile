import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'android_update.dart';

Future<void> downloadApk(
  AndroidRelease release,
  http.Client client,
  File file,
  Completer<void> cancel,
  void Function(double) progress,
) async {
  const idle = Duration(seconds: 30);
  try {
    final request = http.AbortableRequest('GET', release.url, abortTrigger: cancel.future);
    final response = await client.send(request).timeout(idle);
    if (response.statusCode != 200) throw http.ClientException('HTTP ${response.statusCode}');
    if (response.contentLength != null && response.contentLength != release.size) throw UpdateFailure.size;
    var received = 0;
    final sink = file.openWrite();
    try {
      await sink.addStream(
        response.stream.timeout(idle).map((chunk) {
          received += chunk.length;
          if (received > release.size) throw UpdateFailure.size;
          progress(received / release.size);
          return chunk;
        }),
      );
    } finally {
      await sink.close();
    }
    if (received != release.size || await file.length() != release.size) throw UpdateFailure.size;
    if ((await sha256.bind(file.openRead()).single).toString() != release.sha256) throw UpdateFailure.checksum;
    if (cancel.isCompleted) throw http.RequestAbortedException(release.url);
  } catch (_) {
    if (await file.exists()) await file.delete();
    rethrow;
  }
}

Future<void> installUpdate(AndroidRelease release, Completer<void> cancel, void Function(double) progress) async {
  final cache = await getTemporaryDirectory();
  final file = File('${cache.path}/updates/Tenon-arm64.apk');
  await file.parent.create(recursive: true);
  final client = http.Client();
  try {
    await downloadApk(release, client, file, cancel, progress);
  } finally {
    client.close();
  }
  try {
    await const MethodChannel('ade.tenon.mobile/update')
        .invokeMethod<void>('install', {'version': release.version, 'code': release.code});
  } on PlatformException catch (error) {
    await file.delete();
    throw error.code == 'package' ? UpdateFailure.package : UpdateFailure.installer;
  }
}
