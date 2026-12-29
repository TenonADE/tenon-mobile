import 'dart:convert';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

Future<FakeDesk> _desk(WidgetTester tester) async {
  tester.usePhone();
  final desk = (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start();
  }))!;
  desk.sessions = [session('s', title: '附件')];
  return desk;
}

const _file = Attachment(id: 'doc', name: 'memo.txt', mimeType: 'text/plain', size: 1024);

UserMessageItem _message(String id, List<Attachment> files, {String? from, UserMessageItemOrigin? origin}) =>
    UserMessageItem(
      id: id,
      turnId: id,
      status: 'completed',
      text: '',
      attachments: files,
      replyFrom: from,
      origin: origin,
    );

class _Picker extends FilePickerPlatform {
  final saved = <(String, Uint8List)>[];
  bool denied = false;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (denied) throw PlatformException(code: 'permission_denied');
    saved.add((fileName, bytes));
    return Uri.file(fileName);
  }
}

void _serve(FakeDesk desk, List<Attachment> files, List<int> bytes, {int? split}) {
  desk.answer = (request) {
    if (request.command case ReadAttachment(:final attachmentId, :final offset)) {
      final file = files.firstWhere((file) => file.id == attachmentId);
      final start = offset ?? 0;
      return Response(
        requestId: request.requestId,
        result: AttachmentData(
          attachment: file,
          offset: start,
          data: base64Encode(bytes.sublist(start, start == 0 ? split : null)),
        ),
      );
    }
    return null;
  };
}

void main() {
  late _Picker picker;
  setUp(() {
    final original = FilePickerPlatform.instance;
    picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = original);
  });

  testWidgets('已发送的消息显示文件名、大小，点开前不读取', (tester) async {
    final desk = await _desk(tester);
    desk.items['s'] = [
      _message('a', [_file]),
    ];
    await tester.openChat([desk], find.text('memo.txt'));
    expect(find.text('1 KB'), findsOneWidget);
    expect(desk.commands.whereType<ReadAttachment>(), isEmpty);
  });

  testWidgets('其他对话、话题和委派的附件都在来源下方', (tester) async {
    final desk = await _desk(tester);
    desk.items['s'] = [
      _message('a', [_file], from: 'main'),
      _message('b', [_file], origin: UserMessageItemOrigin.fromJson({'kind': 'session', 'sessionId': 'other'})),
      _message('c', [_file], origin: UserMessageItemOrigin.fromJson({'kind': 'delegation', 'delegationId': 'd'})),
    ];
    await tester.openChat([desk], find.text('委派的任务请求批准'));
    expect(find.text('memo.txt'), findsNWidgets(3));
    expect(desk.commands.whereType<ReadAttachment>(), isEmpty);
  });

  testWidgets('缩略图按消息分组，左右循环，放大后拖动不翻页，保存复用原图', (tester) async {
    final desk = await _desk(tester);
    final bytes = (await rootBundle.load('assets/domo/wood/ram/body.webp')).buffer.asUint8List();
    final pictures = [
      for (final id in ['a', 'b', 'c'])
        Attachment(id: id, name: '$id.webp', mimeType: 'image/webp', size: bytes.length),
    ];
    _serve(desk, pictures, bytes);
    desk.items['s'] = [
      _message('other', [pictures.last]),
      _message('mine', [pictures.first, _file, pictures[1]]),
    ];
    final first = mark('查看图片 a.webp');
    await tester.openChat([desk], first);
    await tester.show(find.descendant(of: first, matching: find.byType(RawImage)));
    await tester.tapOn(first);
    final viewer = find.byType(InteractiveViewer);
    await tester.show(viewer);
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.drag(viewer, const Offset(-160, 0));
    await tester.pumpAndSettle();
    await tester.show(find.text('b.webp'));
    await tester.show(viewer);
    await tester.tapOn(find.byTooltip('保存'));
    expect(picker.saved.single.$1, 'b.webp');
    expect(picker.saved.single.$2, bytes);
    await tester.tapOn(find.byTooltip('下一张'));
    await tester.show(find.text('a.webp'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('b.webp'), findsOneWidget);
    final zoom = tester.widget<InteractiveViewer>(viewer).transformationController!;
    zoom.value = Matrix4.diagonal3Values(2, 2, 1);
    await tester.pump();
    await tester.drag(viewer, const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(find.text('b.webp'), findsOneWidget);
    expect(zoom.value.getTranslation().x, lessThan(0));
    expect(desk.commands.whereType<ReadAttachment>().where((read) => read.attachmentId == 'b'), hasLength(1));
    expect(desk.commands.whereType<ReadAttachment>().where((read) => read.attachmentId == 'doc'), isEmpty);
  });

  testWidgets('回复内嵌图单独打开，保存带扩展名的原图', (tester) async {
    final desk = await _desk(tester);
    final bytes = (await rootBundle.load('assets/domo/wood/ram/body.webp')).buffer.asUint8List();
    desk.items['s'] = [agent('a', '![配图](./cover.webp)')];
    desk.answer = (request) => request.command is ReadSessionImage
        ? Response(
            requestId: request.requestId,
            result: SessionImageData(
              version: 'v',
              mimeType: SessionImageDataMimeType.imageWebp,
              size: bytes.length,
              offset: 0,
              data: base64Encode(bytes),
            ),
          )
        : null;
    await tester.openChat([desk], find.text('配图'));
    final image = mark('查看图片 配图');
    await tester.show(find.descendant(of: image, matching: find.byType(Image)));
    await tester.tapOn(image);
    await tester.show(find.byType(InteractiveViewer));
    expect(find.byTooltip('下一张'), findsNothing);
    expect(find.byTooltip('分享图片'), findsOneWidget);
    await tester.tapOn(find.byTooltip('保存'));
    expect(picker.saved.single.$1, 'cover.webp');
    expect(picker.saved.single.$2, bytes);
    expect(desk.commands.whereType<ReadSessionImage>(), hasLength(2));
    expect(desk.commands.whereType<ReadAttachment>(), isEmpty);
  });

  testWidgets('一条消息里没滚到的图片不取', (tester) async {
    final desk = await _desk(tester);
    final pictures = [
      for (var i = 0; i < 20; i++) Attachment(id: '$i', name: '$i.png', mimeType: 'image/png', size: 1),
    ];
    desk.items['s'] = [_message('mine', pictures)];
    _serve(desk, pictures, [1]);
    await tester.openChat([desk], mark('查看图片 19.png'));
    final reads = desk.commands.whereType<ReadAttachment>();
    await tester.waitFor(() => reads.any((read) => read.attachmentId == '19'));
    expect(reads.length, lessThan(20));
    expect(reads.any((read) => read.attachmentId == '0'), isFalse);
    await tester.drag(find.bySubtype<CustomScrollView>(), const Offset(0, 850));
    await tester.waitFor(() => reads.any((read) => read.attachmentId == '0'));
  });

  for (final (name, mime) in [('page.html', 'text/html'), ('icon.svg', 'image/svg+xml')]) {
    testWidgets('$name 分段读取，只显示原文，保存去掉路径', (tester) async {
      final desk = await _desk(tester);
      const text = '<script>测试</script>';
      final bytes = utf8.encode(text);
      final file = Attachment(id: 'a', name: '../tmp\\$name', mimeType: mime, size: bytes.length);
      desk.items['s'] = [
        _message('a', [file]),
      ];
      _serve(desk, [file], bytes, split: 9);
      await tester.openChat([desk], find.text(name));
      await tester.tapOn(find.text(name));
      await tester.show(find.text(text));
      await tester.tapOn(find.byTooltip('保存'));
      expect(picker.saved.single.$1, name);
      expect(picker.saved.single.$2, bytes);
      expect(desk.commands.whereType<ReadAttachment>().map((r) => r.offset), [0, 9]);
    });
  }

  testWidgets('二进制文件交给系统，拒绝后重试不重新读取', (tester) async {
    final desk = await _desk(tester);
    const archive = Attachment(id: 'a', name: 'archive.zip', mimeType: 'application/zip', size: 3);
    desk.items['s'] = [
      _message('a', [archive]),
    ];
    _serve(desk, [archive], [0, 1, 2]);
    picker.denied = true;
    await tester.openChat([desk], find.text('archive.zip'));
    await tester.tapOn(find.text('archive.zip'));
    await tester.show(find.text('系统拒绝保存，请换个位置'));
    picker.denied = false;
    await tester.tapOn(find.text('重试'));
    expect(picker.saved.single.$1, 'archive.zip');
    expect(picker.saved.single.$2, [0, 1, 2]);
    expect(desk.commands.whereType<ReadAttachment>(), hasLength(1));
  });

  testWidgets('读取文件时滚到别处，读完照常保存', (tester) async {
    final desk = await _desk(tester);
    const archive = Attachment(id: 'a', name: 'archive.zip', mimeType: 'application/zip', size: 3);
    desk.items['s'] = [
      for (var i = 0; i < 30; i++) agent('$i', '第 $i 条\n\n第二行\n\n第三行'),
      _message('a', [archive]),
    ];
    Request? held;
    desk.answer = (request) {
      if (request.command is! ReadAttachment) return null;
      held = request;
      return const Pong();
    };
    await tester.openChat([desk], find.text('archive.zip'));
    await tester.tap(find.text('archive.zip'));
    await tester.waitFor(() => held != null);
    final list = tester.state<ScrollableState>(
      find.descendant(of: find.bySubtype<CustomScrollView>(), matching: find.byType(Scrollable)).first,
    );
    list.position.jumpTo(list.position.minScrollExtent);
    await tester.pump();
    await tester.pump();
    expect(find.text('archive.zip').hitTestable(), findsNothing);
    desk.send(
      Response(
        requestId: held!.requestId,
        result: AttachmentData(attachment: archive, offset: 0, data: base64Encode([0, 1, 2])),
      ),
    );
    await tester.waitFor(() => picker.saved.isNotEmpty);
    expect(picker.saved.single.$1, 'archive.zip');
  });

  testWidgets('断线时没读到的缩略图，连上后重新读取', (tester) async {
    final desk = await _desk(tester);
    final bytes = (await rootBundle.load('assets/domo/wood/ram/body.webp')).buffer.asUint8List();
    final file = Attachment(id: 'a', name: 'a.webp', mimeType: 'image/webp', size: bytes.length);
    desk.items['s'] = [
      _message('a', [file]),
    ];
    desk.answer = (request) => request.command is ReadAttachment ? const Pong() : null;
    final computers = await tester.openChat([desk], mark('查看图片 a.webp'));
    await tester.waitFor(() => desk.commands.whereType<ReadAttachment>().isNotEmpty);
    final restore = desk.cut();
    await tester.waitFor(() => computers.all.single.buffering);
    expect(find.textContaining('电脑已离线，连上后再试'), findsNothing);
    await tester.waitOffline();
    await tester.show(find.textContaining('电脑已离线，连上后再试'));
    _serve(desk, [file], bytes);
    restore();
    await tester.show(find.descendant(of: mark('查看图片 a.webp'), matching: find.byType(RawImage)));
  });

  testWidgets('附件被清理时说明原因，重试重新取，错位分段不能保存', (tester) async {
    final desk = await _desk(tester);
    desk.items['s'] = [
      _message('a', [_file]),
    ];
    desk.answer = (request) => request.command is ReadAttachment
        ? Error(
            requestId: request.requestId,
            error: const CommandError(code: 'AttachmentNotFound', message: 'missing'),
          )
        : null;
    await tester.openChat([desk], find.text('memo.txt'));
    await tester.tapOn(find.text('memo.txt'));
    final gone = find.textContaining('可能已清理');
    await tester.show(gone);
    desk.answer = (request) => request.command is ReadAttachment
        ? Response(
            requestId: request.requestId,
            result: const AttachmentData(attachment: _file, offset: 1, data: 'YQ=='),
          )
        : null;
    await tester.tapOn(gone);
    final failed = find.text('没能读取附件 · 重试');
    await tester.show(failed);
    await tester.tapOn(find.byTooltip('保存'));
    expect(picker.saved, isEmpty);
    _serve(desk, [_file], utf8.encode('a' * 1024));
    await tester.tapOn(failed);
    await tester.show(find.text('a' * 1024));
    expect(desk.commands.whereType<ReadAttachment>(), hasLength(3));
  });

  testWidgets('基础中继的快照只剩占位符时说明原因', (tester) async {
    final desk = await _desk(tester);
    desk.relayTier = RelayTier.ordinary;
    desk.items['s'] = [user('a', '[附件]')];
    await tester.openChat([desk], find.text('[附件]'));
    expect(find.textContaining('基础中继不传附件和图片'), findsOneWidget);
    expect(desk.commands.whereType<ReadAttachment>(), isEmpty);
  });

  testWidgets('超过 20 MB 不请求，断线时显示离线', (tester) async {
    final desk = await _desk(tester);
    const large = Attachment(id: 'a', name: 'large.zip', mimeType: 'application/zip', size: 20 * 1024 * 1024 + 1);
    desk.items['s'] = [
      _message('a', [large, _file]),
    ];
    final computers = await tester.openChat([desk], find.text('large.zip'));
    await tester.tapOn(find.text('large.zip'));
    await tester.show(find.textContaining('文件超过 20 MB'));
    computers.all.first.client.close();
    await tester.tapOn(find.text('memo.txt'));
    await tester.show(find.textContaining('电脑已离线，连上后再试'));
    expect(desk.commands.whereType<ReadAttachment>(), isEmpty);
  });
}
