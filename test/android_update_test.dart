import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tenon_mobile/state/android_update.dart';
import 'package:tenon_mobile/state/apk_io.dart';
import 'package:tenon_mobile/state/vault.dart';

const apk = 'Tenon-arm64.apk';
const bytes = [1, 2, 3];
final asset = <String, Object>{
  'name': apk,
  'size': 3,
  'sha256': sha256.convert(bytes).toString(),
  'versionCode': 8,
  'url': 'ignored',
};

Map<String, Object> entry(String v, {bool draft = false, bool? pre, bool android = true}) => {
  'tag_name': 'v$v',
  'draft': draft,
  'prerelease': pre ?? v.contains('-'),
  'assets': [
    if (android) {'name': apk},
    {'name': 'Tenon-arm64.zip'},
  ],
};

MockClient github(List<Object> releases, {Map<String, Object>? android, List<String>? paths}) =>
    MockClient((request) async {
      expect(request.headers.containsKey('authorization'), isFalse);
      expect(request.headers.containsKey('cookie'), isFalse);
      final uri = request.url;
      paths?.add(uri.path);
      if (uri.host == 'api.github.com') {
        expect(uri.path, '/repos/TenonADE/tenon-releases/releases');
        final page = int.parse(uri.queryParameters['page']!);
        return http.Response(jsonEncode(releases.skip((page - 1) * 100).take(100).toList()), 200);
      }
      expect(uri.host, 'github.com');
      expect(uri.path, startsWith('/TenonADE/tenon-releases/releases/download/v'));
      expect(uri.pathSegments.last, 'manifest.json');
      return http.Response(jsonEncode({'version': uri.pathSegments[4].substring(1), 'android': android ?? asset}), 200);
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('默认关闭，只在本地新的一天启动时领取一次，重启、切通道和重新开启不重置', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final vault = Vault();
    final settings = AndroidUpdates(vault, await vault.updates());
    expect(settings.channel, UpdateChannel.stable);
    final today = DateTime(2026, 12, 30);
    expect(await settings.claimStartup(today), isFalse);
    await settings.save(enabled: true);
    expect(await settings.claimStartup(today), isTrue);
    await settings.save(selected: UpdateChannel.alpha, enabled: false);
    final reopened = AndroidUpdates(vault, await vault.updates());
    expect(reopened.channel, UpdateChannel.alpha);
    expect(reopened.automatic, isFalse);
    await reopened.save(enabled: true);
    expect(await reopened.claimStartup(DateTime(2026, 12, 30, 23)), isFalse);
    expect(await reopened.claimStartup(DateTime(2026, 12, 31)), isTrue);
  });

  for (final (channel, version) in [
    (UpdateChannel.stable, '0.2.0'),
    (UpdateChannel.beta, '0.3.0-beta.1'),
    (UpdateChannel.alpha, '0.4.0-alpha.10'),
  ]) {
    test('$channel 分页后只读最高可用 APK 的清单，地址与清单中的 URL 无关', () async {
      final paths = <String>[];
      final client = github([
        entry('1.0.0', android: false),
        entry('2.0.0', draft: true),
        entry('3.0.0', pre: true),
        entry('4.0.0-alpha.1', pre: false),
        entry('5.0.0+123456789abc'),
        entry('6.0.0-alpha.01'),
        ...List.filled(94, entry('0.4.0-alpha.9')),
        entry('0.4.0-alpha.10'),
        entry('0.3.0-beta.1'),
        entry('0.2.0'),
        entry('0.2.0-beta.2'),
      ], paths: paths);
      final release = await AndroidRelease.latest(client, channel, '0.1.0', 7);
      expect(paths, hasLength(3));
      expect(release!.version, version);
      expect(release.url.toString(), 'https://github.com/TenonADE/tenon-releases/releases/download/v$version/$apk');
    });
  }

  test('同一基础版本正式版优先，版本或 versionCode 没有提高均不安装', () async {
    final client = github([entry('0.2.0-alpha.21'), entry('0.2.0'), entry('0.2.0-beta.2')]);
    Future<AndroidRelease?> latest(String v, int code) => AndroidRelease.latest(client, UpdateChannel.alpha, v, code);
    expect((await latest('0.2.0-beta.1', 7))!.version, '0.2.0');
    expect(await latest('0.2.0', 7), isNull);
    expect(await latest('0.3.0-alpha.1', 7), isNull);
    expect(await latest('0.1.0', 8), isNull);
    expect(await latest('0.1.0', 9), isNull);
  });

  test('旧清单、非法文件名、摘要和版本号都不能绕过校验', () async {
    for (final field in [
      {'name': '../app.apk'},
      {'sha256': 'x'},
      {'size': 0},
      {'versionCode': 8.1},
      {'versionCode': 0},
    ]) {
      final client = github([entry('0.2.0')], android: {...asset, ...field});
      await expectLater(
        AndroidRelease.latest(client, UpdateChannel.stable, '0.1.0', 7),
        throwsA(UpdateFailure.manifest),
      );
    }
    final legacy = MockClient(
      (r) async => http.Response(jsonEncode(r.url.host == 'github.com' ? {'version': '0.2.0'} : [entry('0.2.0')]), 200),
    );
    await expectLater(AndroidRelease.latest(legacy, UpdateChannel.stable, '0.1.0', 7), throwsA(UpdateFailure.manifest));
  });

  test('校验落盘文件，长度不符、同长度篡改和取消均删除，成功才保留', () async {
    final dir = await Directory.systemTemp.createTemp('tenon-update-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/$apk');
    final release = (await AndroidRelease.latest(github([entry('0.2.0')]), UpdateChannel.stable, '0.1.0', 7))!;
    final progress = <double>[];
    Future<void> download(List<int> body, {bool abort = false}) {
      final cancel = Completer<void>();
      final client = MockClient((request) async {
        expect(request.url, release.url);
        return http.Response.bytes(body, 200);
      });
      return downloadApk(release, client, file, cancel, (p) {
        progress.add(p);
        if (abort) cancel.complete();
      });
    }

    await download(bytes);
    expect(await file.readAsBytes(), bytes);
    expect(progress.last, 1);
    await expectLater(download([1, 2]), throwsA(UpdateFailure.size));
    expect(await file.exists(), isFalse);
    await expectLater(download([1, 2, 4]), throwsA(UpdateFailure.checksum));
    expect(await file.exists(), isFalse);
    await expectLater(download(bytes, abort: true), throwsA(isA<http.RequestAbortedException>()));
    expect(await file.exists(), isFalse);
  });
}
