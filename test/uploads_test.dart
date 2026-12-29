import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as codec;
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/picture.dart';
import 'package:tenon_mobile/state/timeline.dart';
import 'package:tenon_mobile/state/uploads.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_link.dart';
import 'items.dart';

const _chunk = 512 * 1024;
const _ordinary = Welcome(versions: protocolVersions, version: 4, relayTier: RelayTier.ordinary);
const _direct = Welcome(versions: protocolVersions, version: 4, features: PeerFeatures(attachments: true));

class _Link extends FakeLink {
  final firstUpload = Completer<void>();

  @override
  void send(Message message) {
    super.send(message);
    if (message case Request(command: UploadAttachment()) when !firstUpload.isCompleted) firstUpload.complete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DaemonClient client;
  late Conversation conversation;
  late _Link link;
  late Uploads uploads;

  Iterable<C> sent<C extends Command>() => link.sent.whereType<Request>().map((r) => r.command).whereType<C>();
  UploadAttachment chunk() => sent<UploadAttachment>().last;

  Future<void> reconnect(Welcome host) async {
    link.drop();
    await pumpEventQueue();
    link.receive(host);
    await pumpEventQueue();
  }

  Future<void> finish() async {
    final UploadAttachment(:attachmentId, :name, :size) = chunk();
    link.reply<UploadAttachment>(
      AttachmentUpload(
        received: size,
        attachment: Attachment(id: attachmentId, name: name, mimeType: 'text/plain', size: size),
      ),
    );
    await pumpEventQueue();
  }

  Future<void> reject<C extends Command>(String code) async {
    link.receive(
      Error(
        requestId: link.request<C>().requestId,
        error: CommandError(code: code, message: ''),
      ),
    );
    await pumpEventQueue();
  }

  setUp(() async {
    client = DaemonClient(
      dial: directOnly(() async => link = _Link()),
      onStatus: (status, _) {
        if (status == ConnectionStatus.open) {
          conversation.confirm();
          uploads.resume();
        }
      },
      onRoutes: (_) {},
      onListChanged: (_) {},
      onActivities: (_) {},
      retryDelays: const [Duration.zero],
    );
    conversation = Conversation(client, 's')..timeline = Timeline(snapshot(1, []));
    uploads = conversation.uploads;
    client.start();
    await pumpEventQueue();
    link.receive(_direct);
    await pumpEventQueue();
  });
  tearDown(() => client.close());

  test('发送途中断线又只连上基础中继时不自动重发，不等了可以移除附件再发文字', () async {
    final file = UploadFile('a.txt', Uint8List(1));
    uploads.add(file);
    await pumpEventQueue();
    await finish();
    conversation.draft.text = '看看';
    unawaited(conversation.send());
    await pumpEventQueue();
    expect(sent<SendTurn>(), hasLength(1));

    await reconnect(_ordinary);
    expect(sent<SendTurn>(), isEmpty);
    expect((conversation.uncheckable, conversation.sending), (true, true));
    conversation.stopWaiting();
    expect((conversation.uncheckable, conversation.sending), (false, false));
    expect(conversation.failure!.unconfirmed, isTrue);
    expect((conversation.draft.text, uploads.files.single), ('看看', file));

    uploads.remove(file);
    unawaited(conversation.send());
    await pumpEventQueue();
    expect(sent<SendTurn>().single.attachments, isNull);
  });

  test('分段传原字节，全部收齐后按显示顺序只发附件，确认才清空', () async {
    final first = UploadFile('a.bin', Uint8List(_chunk + 2)..last = 42);
    final second = UploadFile('b.txt', Uint8List(1));
    uploads
      ..add(first)
      ..add(second);
    expect(chunk().attachmentId, matches(RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')));
    expect(chunk().attachmentId, first.id);
    expect(chunk().size, first.bytes.length);
    expect(chunk().offset, 0);
    expect(base64Decode(chunk().data), hasLength(_chunk));
    link.reply<UploadAttachment>(const AttachmentUpload(received: _chunk));
    await pumpEventQueue();
    expect(first.progress, _chunk / first.bytes.length);
    expect(chunk().offset, _chunk);
    expect(base64Decode(chunk().data), [0, 42]);
    await finish();
    expect(first.progress, isNull);
    expect(chunk().attachmentId, second.id);
    await conversation.send();
    expect(sent<SendTurn>(), isEmpty);
    await finish();
    expect(conversation.canSend, isTrue);
    final sending = conversation.send();
    expect(sent<SendTurn>().single.text, '');
    expect(sent<SendTurn>().single.attachments, [first.id, second.id]);
    expect(uploads.files, hasLength(2));
    link.reply<SendTurn>(turn('t', ExecutionStatus.running));
    await sending;
    expect(uploads.files, isEmpty);
  });

  test('断线后基础中继暂停，完整中继从电脑已收的位置续传', () async {
    final file = UploadFile('a.bin', Uint8List(2 * _chunk + 1)..last = 17);
    uploads.add(file);
    link.reply<UploadAttachment>(const AttachmentUpload(received: _chunk));
    await pumpEventQueue();
    expect(chunk().offset, _chunk);
    await reconnect(_ordinary);
    expect(file.failed, isFalse);
    expect(sent<UploadAttachment>(), isEmpty);
    await reconnect(
      const Welcome(
        versions: protocolVersions,
        version: 4,
        relayTier: RelayTier.full,
        features: PeerFeatures(attachments: true),
      ),
    );
    expect(chunk().attachmentId, file.id);
    expect(chunk().offset, 0);
    link.reply<UploadAttachment>(const AttachmentUpload(received: 2 * _chunk));
    await pumpEventQueue();
    expect(chunk().offset, 2 * _chunk);
    expect(base64Decode(chunk().data), [17]);
    await finish();
    expect(uploads.ready, isTrue);
  });

  test('拒绝后继续传下一个，失败项可以重试，发送被拒后保留', () async {
    final first = UploadFile('a', Uint8List(1));
    final second = UploadFile('b', Uint8List(2));
    uploads
      ..add(first)
      ..add(second);
    await reject<UploadAttachment>('InvalidArguments');
    expect(first.failed, isTrue);
    expect(chunk().attachmentId, second.id);
    await finish();
    expect(conversation.canSend, isFalse);
    uploads.retry(first);
    expect(chunk().attachmentId, first.id);
    await finish();
    expect(first.failed, isFalse);
    conversation.send();
    expect(sent<SendTurn>().single.attachments, [first.id, second.id]);
    await reject<SendTurn>('TurnBusy');
    expect(uploads.files, [first, second]);
    expect(conversation.canSend, isTrue);
  });

  test('未前进、越界、提前给出附件或完成时元数据不符都不能发送', () async {
    final file = UploadFile('a', Uint8List(2));
    uploads.add(file);
    for (final reply in [
      const AttachmentUpload(received: 0),
      const AttachmentUpload(received: 3),
      const AttachmentUpload(received: 2),
      const AttachmentUpload(
        received: 2,
        attachment: Attachment(id: 'wrong', name: 'a', mimeType: 'text/plain', size: 2),
      ),
      AttachmentUpload(
        received: 2,
        attachment: Attachment(id: file.id, name: 'a', mimeType: 'text/plain', size: 1),
      ),
      AttachmentUpload(
        received: 1,
        attachment: Attachment(id: file.id, name: 'a', mimeType: 'text/plain', size: 2),
      ),
    ]) {
      link.reply<UploadAttachment>(reply);
      await pumpEventQueue();
      expect(file.failed, isTrue, reason: reply.toJson().toString());
      expect(conversation.canSend, isFalse);
      uploads.retry(file);
    }
    await finish();
    expect(conversation.canSend, isTrue);
  });

  test('上传期间移除，迟到的回复不会触发下一段或挡住后续文件', () async {
    final first = UploadFile('a', Uint8List(_chunk + 1));
    final next = UploadFile('b', Uint8List(1));
    uploads
      ..add(first)
      ..add(next);
    final id = link.request<UploadAttachment>().requestId;
    uploads.remove(first);
    expect(chunk().attachmentId, next.id);
    link.receive(
      Response(
        requestId: id,
        result: const AttachmentUpload(received: _chunk),
      ),
    );
    await pumpEventQueue();
    expect(sent<UploadAttachment>().map((c) => c.attachmentId), [first.id, next.id]);
    await finish();
    expect(uploads.ready, isTrue);
  });

  for (final (name, host) in [('基础中继', _ordinary), ('旧版电脑', oldWelcome)]) {
    test('$name不能上传，传完也不能带附件发消息', () async {
      uploads.add(UploadFile('a', Uint8List(1)));
      await finish();
      await reconnect(host);
      expect(uploads.supported, isFalse);
      conversation.draft.text = '一起发';
      await conversation.send();
      expect(sent<SendTurn>(), isEmpty);
      uploads.add(UploadFile('b', Uint8List(2)));
      expect(sent<UploadAttachment>(), isEmpty);
      uploads.clear();
      expect(conversation.canSend, isTrue);
    });

    test('发送中断后不在$name核对附件，恢复直连才用原请求 ID 核对', () async {
      final file = UploadFile('a', Uint8List(1));
      uploads.add(file);
      await finish();
      conversation.send();
      final id = link.request<SendTurn>().requestId;
      await reconnect(host);
      expect(sent<SendTurn>(), isEmpty);
      expect(uploads.files, [file]);
      await reconnect(_direct);
      expect(link.request<SendTurn>().requestId, id);
      expect(sent<SendTurn>().single.attachments, [file.id]);
      link.reply<SendTurn>(turn('t', ExecutionStatus.running));
      await pumpEventQueue();
      expect(uploads.files, isEmpty);
    });
  }

  test('发送期间文件选择器又读出一个，确认时只清空已发送的附件', () async {
    uploads.add(UploadFile('first', Uint8List(1)));
    await finish();
    final sending = conversation.send();
    final next = UploadFile('next', Uint8List(2));
    uploads.add(next);
    link.reply<SendTurn>(turn('t', ExecutionStatus.running));
    await sending;
    expect(uploads.files, [next]);
    await finish();
    expect(conversation.canSend, isTrue);
  });

  test('限制单个文件大小和一条消息的总个数', () {
    uploads
      ..add(UploadFile('empty', Uint8List(0)))
      ..add(UploadFile('large', Uint8List(20 * 1024 * 1024 + 1)));
    expect(uploads.files, isEmpty);
    for (var i = 0; i < 21; i++) {
      uploads.add(UploadFile('$i', Uint8List(1)));
    }
    expect(uploads.files, hasLength(20));
  });

  test('插话时这一轮刚好结束，开始新一轮仍带上同一组附件', () async {
    conversation.timeline = Timeline(snapshot(1, [], running: 't'));
    final files = [UploadFile('a', Uint8List(1)), UploadFile('b', Uint8List(2))];
    for (final file in files) {
      uploads.add(file);
      await finish();
    }
    final ids = files.map((file) => file.id);
    final sending = conversation.send();
    expect(sent<SteerTurn>().single.attachments, ids);
    await reject<SteerTurn>('TurnNotActive');
    expect(sent<SendTurn>(), isEmpty);
    conversation.timeline!.apply(ended(2, 't'));
    conversation
      ..live = true
      ..pump();
    expect(sent<SendTurn>().single.attachments, ids);
    link.reply<SendTurn>(turn('next', ExecutionStatus.running));
    await sending;
    expect(uploads.files, isEmpty);
  });

  test('移除正在处理的大图，只传后面的文件', () async {
    final first = UploadFile('long.png', codec.encodePng(codec.Image(width: 2500, height: 10)));
    final next = UploadFile('next.txt', Uint8List(1));
    uploads
      ..add(first)
      ..remove(first)
      ..add(next);
    await link.firstUpload.future;
    expect(sent<UploadAttachment>().single.attachmentId, next.id);
    await finish();
    expect(uploads.ready, isTrue);
  });

  test('长边缩到 2000 并按相机 EXIF 方向转正', () async {
    final photo = codec.Image(width: 2500, height: 10)..exif.imageIfd.orientation = 6;
    final result = await shrinkPicture('photo.jpg', codec.encodeJpg(photo));
    final image = codec.decodeJpg(result.bytes)!;
    expect((image.width, image.height), (8, 2000));
  });

  test('模型不支持的透明图片先转 JPEG，透明部分垫白', () async {
    final photo = codec.Image(width: 32, height: 32, numChannels: 4);
    photo.setPixelRgba(31, 31, 255, 0, 0, 255);
    uploads.add(UploadFile('photo.bmp', codec.encodeBmp(photo)));
    await link.firstUpload.future;
    expect(chunk().name, 'photo.jpg');
    final image = codec.decodeJpg(base64Decode(chunk().data))!;
    final pixel = image.getPixel(0, 0);
    expect([pixel.r, pixel.g, pixel.b], everyElement(greaterThan(245)));
    await finish();
  });

  test('超出模型字节上限的小图也会转码', () async {
    final data = codec.encodePng(codec.Image(width: 20, height: 20));
    final large = Uint8List(3840 * 1024 + 1)..setAll(0, data);
    final result = await shrinkPicture('p.png', large);
    expect(result.bytes.length, lessThanOrEqualTo(3840 * 1024));
    expect(codec.decodePng(result.bytes)!.width, 20);
  });

  test('打不开的图片和动图原样保留', () async {
    final broken = Uint8List(10);
    expect((await shrinkPicture('broken.heic', broken)).bytes, same(broken));
    final frames = codec.Image(width: 2100, height: 2)..addFrame();
    for (final data in [codec.encodeGif(frames), codec.encodePng(frames)]) {
      expect((await shrinkPicture('picture.png', data)).bytes, same(data));
    }
  });
}
