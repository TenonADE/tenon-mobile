import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/image_client_io.dart';
import 'package:tenon_mobile/state/session_images.dart';
import 'package:tenon_mobile/ui/session_picture.dart';
import 'package:tenon_mobile/ui/step_rows.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

Future<FakeDesk> _desk(WidgetTester tester) async {
  tester.usePhone();
  final desk = (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start();
  }))!;
  desk.sessions = [session('s', title: '预览检查')];
  final data = (await rootBundle.load('assets/domo/wood/ram/body.webp')).buffer.asUint8List();
  desk.answer = (request) {
    if (request.command case ReadSessionImage(:final offset, :final version)) {
      final start = offset ?? 0;
      final end = version != null && start == 0 ? 512 : data.length;
      return Response(
        requestId: request.requestId,
        result: SessionImageData(
          version: 'file-one',
          mimeType: SessionImageDataMimeType.imageWebp,
          size: data.length,
          offset: start,
          data: base64Encode(data.sublist(start, end)),
        ),
      );
    }
    return null;
  };
  return desk;
}

ToolItem _read({ItemStatus status = ItemStatus.completed, bool embedded = false}) => ToolItem(
  id: 'view',
  turnId: 't',
  status: status,
  kind: ToolKind.read,
  title: 'image_view',
  rawInput: '/tmp/screen.png',
  locations: const [ToolLocation(path: '/tmp/screen.png')],
  content: [
    if (embedded) ...[
      const MarkdownContent(text: '第 1 张'),
      const RefContent(uri: 'tenon-image:1', title: '截图', mimeType: 'image/png'),
    ],
  ],
);

class _UnusedDaemon extends Fake implements DaemonClient {}

void main() {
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

  testWidgets('短断线期间回复图片不显示离线，恢复后重新读取缩略图', (tester) async {
    final desk = await _desk(tester);
    final answer = desk.answer;
    desk.items['s'] = [agent('reply', '![界面预览](./sample.png)')];
    desk.answer = (request) => request.command is ReadSessionImage ? const Pong() : null;
    final computers = await tester.openChat([desk], find.byType(SessionPicture));
    await tester.waitFor(() => desk.commands.whereType<ReadSessionImage>().isNotEmpty);
    final restore = desk.cut();
    await tester.waitFor(() => computers.all.single.buffering);
    expect(find.textContaining('电脑已离线'), findsNothing);
    desk.answer = answer;
    restore();
    await tester.show(find.descendant(of: find.byType(SessionPicture), matching: find.byType(Image)));
  });

  testWidgets('手机回复先取缩略图，点开才按原版本分段取原图，关掉仍在同一对话', (tester) async {
    final desk = await _desk(tester);
    desk.items['s'] = [agent('reply', '![界面预览](./hello%20world.png)\n\n[头像](avatar.webp)')];
    await tester.openChat([desk], find.text('界面预览'));
    final reads = desk.commands.whereType<ReadSessionImage>();
    await tester.waitFor(() => reads.length == 2 && find.byType(Image).evaluate().length >= 2);
    expect(reads.map((r) => r.path), unorderedEquals(['hello world.png', 'avatar.webp']));
    expect(reads.every((r) => r.sessionId == 's' && r.offset == null && r.version == null), isTrue);
    await tester.tapOn(mark('查看图片 界面预览'));
    await tester.show(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    expect(reads.skip(2).map((r) => (r.version, r.offset)), [('file-one', 0), ('file-one', 512)]);
    await tester.tapOn(find.byTooltip('关闭预览'));
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.text('界面预览'), findsOneWidget);
    expect(reads, hasLength(4));
  });

  for (final embedded in [false, true]) {
    testWidgets('读图只在详情展开时请求，传条目编号和内容下标（内嵌 $embedded）', (tester) async {
      final desk = await _desk(tester);
      desk.items['s'] = [_read(embedded: embedded)];
      final label = find.textContaining('screen.png', findRichText: true);
      await tester.openChat([desk], label);
      final reads = desk.commands.whereType<ReadSessionImage>();
      expect(reads, isEmpty);
      await tester.tapOn(label);
      await tester.waitFor(() => reads.isNotEmpty);
      expect(reads.single.itemId, 'view');
      expect(reads.single.path, isNull);
      expect(reads.single.contentIndex, embedded ? 1 : null);
      expect(find.textContaining('tenon-image:'), findsNothing);
    });
  }

  testWidgets('网址只在点按后加载，代码、用户名密码和失败的工具都不读图', (tester) async {
    final desk = await _desk(tester);
    desk.items['s'] = [
      _read(status: ItemStatus.failed),
      agent(
        'reply',
        'https://example.org/photo.jpg\n\n[图](https://other.org/a.webp)\n\n'
            '![受限](https://user:pass@third.org/x.png)\n\n~~~\n![代码](a.png)\n~~~',
      ),
    ];
    await tester.openChat([desk], find.text('加载 example.org 的图片'));
    expect(find.text('加载 other.org 的图片'), findsOneWidget);
    await tester.tapOn(find.textContaining('screen.png', findRichText: true).first);
    expect(find.byType(SessionPicture), findsNWidgets(2));
    expect(desk.commands.whereType<ReadSessionImage>(), isEmpty);
  });

  testWidgets('外部图片在点按后才访问一次，放大复用已加载的内容', (tester) async {
    final desk = await _desk(tester);
    desk.items['s'] = [agent('a', '[配图](https://images.example.org/a.webp?size=800)')];
    final requests = <http.Request>[];
    final bytes = (await rootBundle.load('assets/domo/wood/ram/body.webp')).buffer.asUint8List();
    final computers = await tester.openChat([desk], find.text('加载 images.example.org 的图片'));
    computers.all.first.conversation('s').images.createClient = () => MockClient((request) async {
      requests.add(request);
      return http.Response.bytes(bytes, 200, headers: {'content-type': 'image/webp'});
    });
    expect(requests, isEmpty);
    await tester.tapOn(find.text('加载 images.example.org 的图片'));
    await tester.show(mark('查看图片 配图'));
    await tester.tapOn(mark('查看图片 配图'));
    await tester.show(find.byType(InteractiveViewer));
    expect(requests.single.url.toString(), 'https://images.example.org/a.webp?size=800');
    expect(requests.single.followRedirects, isFalse);
    expect(requests.single.headers, isNot(contains('cookie')));
    expect(desk.commands.whereType<ReadSessionImage>(), isEmpty);
  });

  testWidgets('旧电脑只显示文字，发送层拒绝未协商的取图请求', (tester) async {
    final desk = await _desk(tester);
    desk
      ..sessionImages = false
      ..items['s'] = [agent('reply', '![旧截图](old.png) [图集](gallery.png)')];
    final computers = await tester.openChat([desk], find.text('旧截图'));
    expect(find.byType(SessionPicture), findsNothing);
    await expectLater(
      computers.all.first.client.request(const ReadSessionImage(sessionId: 's', path: 'old.png')),
      throwsA(isA<RequestFailed>().having((e) => e.isCode('PeerUnsupported'), 'unsupported', isTrue)),
    );
    expect(desk.commands.whereType<ReadSessionImage>(), isEmpty);
  });

  testWidgets('图片已替换时不展示拼接结果，重试从新缩略图开始', (tester) async {
    final desk = await _desk(tester);
    final answer = desk.answer!;
    desk
      ..items['s'] = [agent('reply', '![预览](file.png)')]
      ..answer = (request) {
        if (request.command case ReadSessionImage(version: _?)) {
          return Error(
            requestId: request.requestId,
            error: const CommandError(code: 'ImageChanged', message: 'changed'),
          );
        }
        return answer(request);
      };
    await tester.openChat([desk], find.text('预览'));
    await tester.waitFor(
      () => find.descendant(of: find.byType(SessionPicture), matching: find.byType(Image)).evaluate().isNotEmpty,
    );
    await tester.tapOn(mark('查看图片 预览'));
    await tester.tapOn(find.text('图片已更改 · 重试'));
    final reads = desk.commands.whereType<ReadSessionImage>();
    await tester.waitFor(() => reads.length == 3);
    expect(reads.last.version, isNull);
    expect(find.byType(InteractiveViewer), findsNothing);
  });

  testWidgets('平板点编辑步骤看已有补丁，不依赖当前目录或 Git', (tester) async {
    final desk = await _desk(tester);
    tester.view.physicalSize = const Size(834 * 3, 1194 * 3);
    desk.items['s'] = [
      const ToolItem(
        id: 'file',
        turnId: 't',
        status: ItemStatus.completed,
        kind: ToolKind.edit,
        title: 'Edit',
        locations: [],
        rawInput: null,
        content: [
          DiffContent(
            path: 'notes/plan.md',
            oldText: '旧版',
            newText: '新版',
            hunks: [],
            additions: 1,
            deletions: 1,
            truncated: false,
          ),
        ],
      ),
    ];
    final label = find.descendant(
      of: find.byType(StepsRow),
      matching: find.textContaining('plan.md', findRichText: true),
    );
    await tester.openChat([desk], label);
    expect(find.byType(DiffView), findsNothing);
    await tester.tapOn(label);
    expect(find.byType(DiffView), findsOneWidget);
    expect(find.textContaining('- 旧版', findRichText: true), findsWidgets);
    expect(find.textContaining('+ 新版', findRichText: true), findsWidgets);
    expect(desk.commands.whereType<ReadSessionImage>(), isEmpty);
  });
}
