import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/image_client_io.dart';
import 'package:tenon_mobile/state/session_images.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_link.dart';

class _UnusedDaemon extends Fake implements DaemonClient {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('外图超过 20 MiB 就拒绝，失败后可以重新请求', () async {
    final images = SessionImages(_UnusedDaemon(), 's');
    final url = Uri.parse('https://example.org/a.png');
    images.createClient = () => MockClient.streaming(
      (request, _) async => http.StreamedResponse(const Stream.empty(), 200, contentLength: 20 * 1024 * 1024 + 1),
    );
    await expectLater(images.loadExternalImage(url), throwsA(MediaProblem.tooLarge));
    images.createClient = () =>
        MockClient((_) async => http.Response.bytes([1], 200, headers: {'content-type': 'image/png'}));
    expect(await images.loadExternalImage(url), [1]);
  });

  test('外链只允许公网 IPv4 和 IPv6', () {
    for (final host in [
      '0.0.0.0',
      '10.0.0.1',
      '100.64.1.1',
      '127.0.0.1',
      '169.254.169.254',
      '172.31.0.1',
      '192.0.0.1',
      '192.0.2.1',
      '192.168.1.2',
      '198.18.2.1',
      '198.51.100.2',
      '203.0.113.2',
      '224.0.0.1',
      '255.255.255.255',
      '::1',
      '::ffff:127.0.0.1',
      'fe80::1',
      'fc00::1',
      '2001:db8::1',
      '2001::1',
      '2002:7f00:1::',
    ]) {
      expect(isPublicImageAddress(InternetAddress(host)), isFalse, reason: host);
    }
    for (final host in ['8.8.8.8', '172.32.0.1', '100.128.0.1', '2606:4700:4700::1111', '2001:4860:4860::8888']) {
      expect(isPublicImageAddress(InternetAddress(host)), isTrue, reason: host);
    }
  });

  test('真实图片客户端拒绝连接到回环地址', () async {
    useRealNetwork();
    final images = SessionImages(_UnusedDaemon(), 's');
    for (final host in ['127.0.0.1', '[::1]']) {
      await expectLater(
        images.loadExternalImage(Uri.parse('https://$host/a.png')),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', 'Non-public image address')),
      );
    }
  });

  test('外链允许经过相对路径和跨域 HTTPS 跳转', () async {
    final requests = <http.Request>[];
    final images = SessionImages(_UnusedDaemon(), 's');
    images.createClient = () => MockClient((request) async {
      requests.add(request);
      return switch (requests.length) {
        1 => http.Response('', 302, headers: {'location': '../raw', 'set-cookie': 'a=b'}),
        2 => http.Response('', 307, headers: {'location': 'https://cdn.example.org/a.png'}),
        _ => http.Response.bytes([1, 2], 200, headers: {'content-type': 'image/png'}),
      };
    });
    expect(await images.loadExternalImage(Uri.parse('https://example.org/path/a.png')), [1, 2]);
    expect(requests.map((r) => r.url.toString()), [
      'https://example.org/path/a.png',
      'https://example.org/raw',
      'https://cdn.example.org/a.png',
    ]);
    expect(
      requests.every(
        (r) => !r.followRedirects && !r.headers.containsKey('cookie') && !r.headers.containsKey('referer'),
      ),
      isTrue,
    );
  });

  test('每次跳转都检查端口、用户信息、HTTPS 降级和跳转次数', () async {
    final images = SessionImages(_UnusedDaemon(), 's');
    for (final location in [
      'https://example.org:81/b',
      'https://name@example.org/b',
      'http://example.org/b',
      '/loop',
    ]) {
      var count = 0;
      images.createClient = () => MockClient((request) async {
        count++;
        return http.Response('', 301, headers: {'location': location});
      });
      await expectLater(images.loadExternalImage(Uri.parse('https://example.org/a.png')), throwsFormatException);
      expect(count, location == '/loop' ? 4 : 1, reason: location);
    }
  });

  group('从电脑读取', () {
    late FakeLink link;
    late DaemonClient client;
    late SessionImages images;
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));

    setUp(() async {
      link = FakeLink();
      client = DaemonClient(
        dial: directOnly(() async => link),
        onStatus: (_, _) {},
        onRoutes: (_) {},
        onListChanged: (_) {},
        onActivities: (_) {},
      )..start();
      await settle();
      link.receive(
        const Welcome(
          versions: protocolVersions,
          version: 4,
          features: PeerFeatures(sessionImages: true, attachments: true),
        ),
      );
      await settle();
      images = SessionImages(client, 's');
    });
    tearDown(() => client.close());

    const file = Attachment(id: 'f', name: 'a.txt', size: 4, mimeType: 'text/plain');
    AttachmentData part(int offset, List<int> bytes, {String id = 'f'}) => AttachmentData(
      attachment: Attachment(id: id, name: 'a.txt', size: 4, mimeType: 'text/plain'),
      offset: offset,
      data: base64Encode(bytes),
    );

    test('附件分段接起来，读过的不再请求', () async {
      final bytes = images.attachment(file);
      link.reply<ReadAttachment>(part(0, [1, 2]));
      await settle();
      expect((link.request<ReadAttachment>().command as ReadAttachment).offset, 2);
      link.reply<ReadAttachment>(part(2, [3, 4]));
      expect(await bytes, [1, 2, 3, 4]);
      final requests = link.sent.length;
      expect(await images.attachment(file), [1, 2, 3, 4]);
      expect(link.sent, hasLength(requests));
    });

    test('错位、越界和别的附件都不接受，失败后可以重取；太大的不请求', () async {
      for (final bad in [
        part(1, [1]),
        part(0, [1, 2, 3, 4, 5]),
        part(0, [1], id: 'other'),
        part(0, []),
      ]) {
        final failed = expectLater(images.attachment(file), throwsFormatException);
        link.reply<ReadAttachment>(bad);
        await failed;
      }
      final requests = link.sent.length;
      const large = Attachment(id: 'l', name: 'a', size: 20 * 1024 * 1024 + 1, mimeType: 'text/plain');
      await expectLater(images.attachment(large), throwsA(MediaProblem.tooLarge));
      expect(link.sent, hasLength(requests));
    });

    test('回复里的临时图片带上回复编号，原图每一段都沿用同一来源', () async {
      const path = '/private/tmp/shot.png';
      Future<List<int>> load([String? version]) async =>
          (await images.read(path: path, replyId: 'reply', version: version, active: () => true)).bytes;
      void send(List<int> data, {int? offset}) {
        final command = link.request<ReadSessionImage>().command as ReadSessionImage;
        expect((command.path, command.replyId, command.itemId, command.offset), (path, 'reply', null, offset));
        link.reply<ReadSessionImage>(
          SessionImageData(
            version: 'v',
            mimeType: SessionImageDataMimeType.imagePng,
            size: offset == null ? data.length : 4,
            offset: offset ?? 0,
            data: base64Encode(data),
          ),
        );
      }

      final thumb = load();
      send([8]);
      expect(await thumb, [8]);
      final original = load('v');
      send([1, 2], offset: 0);
      await settle();
      send([3, 4], offset: 2);
      expect(await original, [1, 2, 3, 4]);
    });

    test('图片版本变了不拼接', () async {
      SessionImageData image(String version, int offset, List<int> bytes) => SessionImageData(
        version: version,
        mimeType: SessionImageDataMimeType.imagePng,
        size: 4,
        offset: offset,
        data: base64Encode(bytes),
      );
      final failed = expectLater(images.read(path: 'a.png', version: 'v1', active: () => true), throwsFormatException);
      link.reply<ReadSessionImage>(image('v1', 0, [1, 2]));
      await settle();
      link.reply<ReadSessionImage>(image('v2', 2, [3, 4]));
      await failed;
    });
  });
}
