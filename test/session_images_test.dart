import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/session_images.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_link.dart';

class _UnusedDaemon extends Fake implements DaemonClient {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('外部图片', () {
    final images = SessionImages(_UnusedDaemon(), 's');
    late HttpServer server;
    late Uri base;

    setUpAll(() async {
      useRealNetwork();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = Uri.parse('http://127.0.0.1:${server.port}');
      server.listen((request) async {
        final response = request.response;
        final path = request.uri.path;
        if (path == '/credentials') {
          await response.redirect(base.replace(userInfo: 'a:b'));
          return;
        }
        if (path == '/redirect') {
          response.headers.set('set-cookie', 'session=test');
          await response.redirect(Uri.parse('/image'));
          return;
        }
        for (final header in ['authorization', 'cookie', 'referer']) {
          expect(request.headers[header], isNull, reason: header);
        }
        if (path == '/missing') response.statusCode = 404;
        if (path != '/untyped') {
          response.headers.set('content-type', path == '/binary' ? 'binary/octet-stream' : 'application/octet-stream');
        }
        if (path == '/large') response.add(Uint8List(20 * 1024 * 1024));
        response.add(pixel);
        await response.close();
      });
    });
    tearDownAll(() => server.close(force: true));

    test('本机非默认端口可直接加载或跳转加载，不带凭据和来源页', () async {
      expect(await images.loadExternalImage(base.resolve('/image')), pixel);
      expect(await images.loadExternalImage(base.resolve('/redirect')), pixel);
    });

    test('PNG 即使标成二进制或没有 Content-Type 也能加载', () async {
      expect(await images.loadExternalImage(base.resolve('/binary')), pixel);
      expect(await images.loadExternalImage(base.resolve('/untyped')), pixel);
    });

    test('拒绝非 200、分块超过 20 MiB、非 HTTP(S) 和带凭据的地址', () async {
      await expectLater(images.loadExternalImage(base.resolve('/missing')), throwsFormatException);
      await expectLater(images.loadExternalImage(base.resolve('/large')), throwsA(MediaProblem.tooLarge));
      await expectLater(images.loadExternalImage(Uri.parse('file:///tmp/a.png')), throwsFormatException);
      await expectLater(images.loadExternalImage(base.replace(userInfo: 'a:b')), throwsFormatException);
      await expectLater(images.loadExternalImage(base.resolve('/credentials')), throwsFormatException);
    });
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
