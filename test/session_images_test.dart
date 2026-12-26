import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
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

void main() {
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
    await http.runWithClient(
      () async {
        await tester.openChat([desk], find.text('加载 images.example.org 的图片'));
        expect(requests, isEmpty);
        await tester.tapOn(find.text('加载 images.example.org 的图片'));
        await tester.show(mark('查看图片 配图'));
        await tester.tapOn(mark('查看图片 配图'));
        await tester.show(find.byType(InteractiveViewer));
        expect(requests.single.url.toString(), 'https://images.example.org/a.webp?size=800');
        expect(requests.single.followRedirects, isFalse);
        expect(requests.single.headers, isNot(contains('cookie')));
        expect(desk.commands.whereType<ReadSessionImage>(), isEmpty);
      },
      () => MockClient((request) async {
        requests.add(request);
        return http.Response.bytes(bytes, 200, headers: {'content-type': 'image/webp'});
      }),
    );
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
    final label = find.textContaining('plan.md', findRichText: true);
    await tester.openChat([desk], label);
    expect(find.byType(DiffView), findsNothing);
    await tester.tapOn(label);
    expect(find.byType(DiffView), findsOneWidget);
    expect(find.textContaining('- 旧版', findRichText: true), findsWidgets);
    expect(find.textContaining('+ 新版', findRichText: true), findsWidgets);
    expect(desk.commands.whereType<ReadSessionImage>(), isEmpty);
  });
}
