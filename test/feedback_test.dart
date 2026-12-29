import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/feedback_api.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/feedback.dart';
import 'package:tenon_mobile/state/feedback_platform.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';

/// 最小合法 MP4 文件头（含 ftyp isom）。
Uint8List _fakeMp4Bytes([int totalLength = 256]) {
  final out = Uint8List(totalLength);
  out.setRange(0, 12, [0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6f, 0x6d]);
  for (var i = 12; i < totalLength; i++) {
    out[i] = i % 251;
  }
  return out;
}

/// 构造一段 gzip 压缩的 JSONL 日志。
Uint8List _gzipLog(List<String> lines) => Uint8List.fromList(gzip.encode(utf8.encode('${lines.join('\n')}\n')));

/// 仅支持流式读取的假文件：当 [allowReadBytes] 为 false 时故意让 `readAsBytes()` 抛错，
/// 验证大录屏绝不整份读进内存。
base class _StreamOnlyFile extends PlatformFile {
  _StreamOnlyFile(this.name, {required this.chunks, int? reportedSize, this.allowReadBytes = false})
    : _reportedSize = reportedSize ?? chunks.fold<int>(0, (sum, part) => sum + part.length);

  @override
  final String name;
  final List<Uint8List> chunks;
  final int _reportedSize;
  final bool allowReadBytes;
  int streamOpened = 0;

  @override
  int? lengthSync() => _reportedSize;

  @override
  Future<int?> length() async => _reportedSize;

  @override
  Stream<Uint8List> readAsByteStream() {
    streamOpened++;
    return Stream<Uint8List>.fromIterable(chunks);
  }

  @override
  Future<Uint8List> readAsBytes() async {
    if (!allowReadBytes) throw UnsupportedError('大文件不能整份读进内存');
    final builder = BytesBuilder(copy: false);
    for (final chunk in chunks) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 记录所有 HTTP 请求的假客户端，绝不访问真实网络。
class _RecordedRequest {
  _RecordedRequest({
    required this.method,
    required this.url,
    required this.headers,
    required this.contentLength,
    required this.body,
  });

  final String method;
  final Uri url;
  final Map<String, String> headers;
  final int? contentLength;
  final Uint8List body;
}

class _FakeHttpClient extends http.BaseClient {
  _FakeHttpClient(this.handler, this.recorded);

  final Future<http.StreamedResponse> Function(_RecordedRequest request) handler;
  final List<_RecordedRequest> recorded;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request.finalize()) {
      builder.add(chunk);
    }
    final rec = _RecordedRequest(
      method: request.method,
      url: request.url,
      headers: Map<String, String>.from(request.headers),
      contentLength: request.contentLength,
      body: builder.takeBytes(),
    );
    recorded.add(rec);
    return handler(rec);
  }
}

class _PausedBackpressureClient extends http.BaseClient {
  _PausedBackpressureClient({required this.onFirstChunk, required this.resumeSignal});

  final void Function() onFirstChunk;
  final Future<void> resumeSignal;
  final received = BytesBuilder(copy: false);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final done = Completer<void>();
    var pausedOnce = false;
    late StreamSubscription<List<int>> sub;
    sub = request.finalize().listen(
      (chunk) {
        received.add(chunk);
        if (!pausedOnce) {
          pausedOnce = true;
          sub.pause();
          onFirstChunk();
          unawaited(resumeSignal.then((_) => sub.resume()));
        }
      },
      onDone: done.complete,
      onError: done.completeError,
      cancelOnError: true,
    );
    await done.future;
    return _jsonResponse(201);
  }
}

class _HangingResponseClient extends http.BaseClient {
  _HangingResponseClient({required this.hangOnFileUpload});

  final bool hangOnFileUpload;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await for (final _ in request.finalize()) {
      // 先把请求体消费完，模拟上传完字节后等待服务端响应卡住。
    }
    final isFile = request.url.path.contains('/files/');
    if (isFile == hangOnFileUpload) {
      return Completer<http.StreamedResponse>().future;
    }
    return _jsonResponse(201);
  }
}

http.StreamedResponse _jsonResponse(int statusCode, [Object body = const <String, Object?>{}]) =>
    http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), statusCode);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('反馈纯逻辑与流式上传', () {
    test('默认服务地址为官方地址', () {
      expect(defaultFeedbackUrl, 'https://feedback.tenon.fans');
    });

    test('后台 isolate 限量解压 gzip 日志只返回最后一段', () async {
      final lines = [for (var i = 1; i <= 300; i++) '{"seq":$i,"msg":"日志条目-$i"}'];
      final gz = _gzipLog(lines);
      final preview = await previewGzipLog(gz, maxBytes: 2048, maxLines: 20);
      expect(preview.trimmed, isTrue);
      final outLines = preview.text.split('\n');
      expect(outLines.length, lessThanOrEqualTo(20));
      expect(outLines.last, '{"seq":300,"msg":"日志条目-300"}');
    });

    test('超过 50 MB 的录屏直接拒绝并提示剪短，不读入内存；合法录屏流式上传', () async {
      useRealNetwork();
      final computers = await Computers.load();
      addTearDown(computers.dispose);

      // 51 MB 录屏：只读 16 字节头即拒绝。
      final hugeVideo = _StreamOnlyFile('long.mp4', chunks: [_fakeMp4Bytes(32)], reportedSize: 51 * 1024 * 1024);
      final issues = await computers.feedback.addPickedFiles([hugeVideo], computers);
      expect(issues.single.kind, FeedbackPickIssueKind.videoTooLarge);
      expect(computers.feedback.attachments, isEmpty);

      // 合法录屏：分两块流式上传，不调用 readAsBytes。
      final mp4 = _fakeMp4Bytes(120);
      final okVideo = _StreamOnlyFile(
        'clip.mp4',
        chunks: [Uint8List.sublistView(mp4, 0, 50), Uint8List.sublistView(mp4, 50)],
      );
      final okIssues = await computers.feedback.addPickedFiles([okVideo], computers);
      expect(okIssues, isEmpty);
      expect(computers.feedback.attachments.single.kind, FeedbackFileKind.video);

      final recorded = <_RecordedRequest>[];
      computers.feedback
        ..useHttpClient(() => _FakeHttpClient((_) async => _jsonResponse(201), recorded))
        ..setText('录屏复现问题');
      await computers.feedback.submit(computers, appVersion: '1.2.3 (4)');

      expect(computers.feedback.done, isNotNull);
      expect(recorded.length, 2);
      expect(recorded[1].method, 'PUT');
      expect(recorded[1].contentLength, mp4.length);
      expect(recorded[1].body, mp4);
    });

    test('uploadFile 具备背压：接收端暂停消费时，源流不会被一次读完', () async {
      const totalChunks = 10;
      const chunkSize = 1024;
      var produced = 0;
      final progress = <int>[];
      final firstChunkArrived = Completer<void>();
      final resume = Completer<void>();
      late _PausedBackpressureClient fakeClient;
      final api = FeedbackApi(
        createClient: () => fakeClient = _PausedBackpressureClient(
          onFirstChunk: () {
            if (!firstChunkArrived.isCompleted) firstChunkArrived.complete();
          },
          resumeSignal: resume.future,
        ),
      );

      final file = FeedbackFile(
        id: newUuid(),
        kind: FeedbackFileKind.video,
        name: 'slow.mp4',
        size: totalChunks * chunkSize,
      );

      Stream<List<int>> source() async* {
        for (var i = 0; i < totalChunks; i++) {
          produced++;
          yield Uint8List(chunkSize)..fillRange(0, chunkSize, i);
        }
      }

      final uploadFuture = api.uploadFile(newUuid(), file, source, onProgress: (sent, _) => progress.add(sent));

      await firstChunkArrived.future;
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // 接收端已暂停，源流只能向前读出极少缓冲块，绝不能一次把 10 块全读完。
      expect(produced, lessThan(totalChunks));
      expect(progress.last, lessThan(file.size));

      resume.complete();
      await uploadFuture;

      expect(produced, totalChunks);
      expect(fakeClient.received.length, file.size);
      expect(progress.last, file.size);
    });

    test('moov / wide 等非 ftyp 开头的文件视为格式不支持', () async {
      useRealNetwork();
      final computers = await Computers.load();
      addTearDown(computers.dispose);

      Uint8List boxBytes(String tag) {
        final out = Uint8List(32);
        out.setRange(0, 8, [0x00, 0x00, 0x00, 0x20, ...tag.codeUnits]);
        return out;
      }

      for (final tag in ['moov', 'mdat', 'wide', 'free']) {
        final bad = _StreamOnlyFile('clip_$tag.mov', chunks: [boxBytes(tag)]);
        final issues = await computers.feedback.addPickedFiles([bad], computers);
        expect(issues.single.kind, FeedbackPickIssueKind.unsupportedType, reason: '$tag 应被拒绝');
      }
      expect(computers.feedback.attachments, isEmpty);
    });

    test('submitText 超时与 uploadFile 等响应超时均按网络错误失败并保留表单', () async {
      useRealNetwork();
      final computers = await Computers.load();
      addTearDown(computers.dispose);

      // 1) submitText 30s 超时（测试注入 40ms）。
      computers.feedback
        ..useApi(
          FeedbackApi(
            createClient: () => _HangingResponseClient(hangOnFileUpload: false),
            submitTimeout: const Duration(milliseconds: 40),
          ),
        )
        ..setText('提交文字超时测试');
      await computers.feedback.submit(computers, appVersion: '1.2.3 (4)');
      expect(computers.feedback.done, isNull);
      expect(computers.feedback.failure?.textAlreadyReceived, isFalse);
      expect(computers.feedback.failure?.error.cause, isA<TimeoutException>());
      expect(computers.feedback.text, '提交文字超时测试');

      // 2) uploadFile 上传完字节后等响应 60s 超时（测试注入 40ms）。
      final mp4 = _fakeMp4Bytes(64);
      await computers.feedback.addPickedFiles([
        _StreamOnlyFile('hang.mp4', chunks: [mp4]),
      ], computers);
      computers.feedback.useApi(
        FeedbackApi(
          createClient: () => _HangingResponseClient(hangOnFileUpload: true),
          uploadResponseTimeout: const Duration(milliseconds: 40),
        ),
      );
      await computers.feedback.submit(computers, appVersion: '1.2.3 (4)');
      expect(computers.feedback.done, isNull);
      expect(computers.feedback.textSubmitted, isTrue);
      expect(computers.feedback.failure?.textAlreadyReceived, isTrue);
      expect(computers.feedback.failure?.error.cause, isA<TimeoutException>());
      expect(computers.feedback.remainingUploadCount, 1);
    });

    test('失败后不改内容重试沿用原编号，改任意表单内容后换新提交编号与附件编号', () async {
      useRealNetwork();
      final desk1 = await FakeDesk.start(name: '电脑甲');
      final desk2 = await FakeDesk.start(name: '电脑乙');
      desk1.logs = LogData(data: base64Encode(_gzipLog(['{"a":1}'])), truncated: false);
      desk2.logs = LogData(data: base64Encode(_gzipLog(['{"b":2}'])), truncated: false);
      final computers = await Computers.load();
      addTearDown(() async {
        computers.dispose();
        await desk1.host.close();
        await desk2.host.close();
      });
      await computers.pair(desk1.host.link());
      await computers.pair(desk2.host.link());
      for (var i = 0; i < 100 && computers.all.any((c) => c.status != ConnectionStatus.open); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      final store = computers.feedback;
      store.prepareForOpen(computers, const FeedbackSeed(page: 'settings'));
      await store.addPickedFiles([
        _StreamOnlyFile('a.png', chunks: [pixel], allowReadBytes: true),
      ], computers);
      await store.fetchLogs(computers.all.first);
      store.setText('原始描述');

      final recorded = <_RecordedRequest>[];
      var shouldFail = true;
      store.useHttpClient(
        () => _FakeHttpClient((_) async => shouldFail ? _jsonResponse(500) : _jsonResponse(201), recorded),
      );

      final id1 = store.submissionId;
      final fileId1 = store.attachments.single.id;
      final logId1 = store.cachedLog!.fileId;

      // 首次提交失败。
      await store.submit(computers, appVersion: '1.2.3 (4)');
      expect(store.failure, isNotNull);

      // 未改内容直接重试：编号与附件/日志 ID 均保持不变。
      await store.submit(computers, appVersion: '1.2.3 (4)');
      expect(store.submissionId, id1);
      expect(store.attachments.single.id, fileId1);
      expect(store.cachedLog!.fileId, logId1);
      expect(recorded[0].url.path, '/v1/feedback/$id1');
      expect(recorded[1].url.path, '/v1/feedback/$id1');

      // 失败后修改文字：提交编号、附件 ID、缓存日志 fileId 必须全部换新。
      store.setText('修改后的描述');
      final id2 = store.submissionId;
      final fileId2 = store.attachments.single.id;
      final logId2 = store.cachedLog!.fileId;
      expect(id2, isNot(id1));
      expect(fileId2, isNot(fileId1));
      expect(logId2, isNot(logId1));

      // 新编号再次提交失败后，修改联系方式也应换新编号。
      await store.submit(computers, appVersion: '1.2.3 (4)');
      store.setContact('new@example.com');
      final id3 = store.submissionId;
      expect(id3, isNot(id2));

      // 失败后切换日志开关应换新编号。
      await store.submit(computers, appVersion: '1.2.3 (4)');
      store.setIncludeLog(false, computers);
      final id4 = store.submissionId;
      expect(id4, isNot(id3));

      // 失败后切换日志来源电脑应换新编号。
      store.setIncludeLog(true, computers);
      await store.submit(computers, appVersion: '1.2.3 (4)');
      store.selectLogComputer(computers.all.last.host.id);
      final id5 = store.submissionId;
      expect(id5, isNot(id4));

      // 失败后从另一台电脑的错误提示进来，日志来源变了，也应换新编号。
      await store.submit(computers, appVersion: '1.2.3 (4)');
      store.prepareForOpen(computers, FeedbackSeed(computerId: computers.all.first.host.id, errorCode: 'load_failed'));
      expect(store.submissionId, isNot(id5));

      // 失败后增删附件应换新编号。
      await store.submit(computers, appVersion: '1.2.3 (4)');
      store.removeAttachment(store.attachments.single);
      final id6 = store.submissionId;
      expect(recorded.last.url.path, isNot('/v1/feedback/$id6'));

      // 再次添加附件并提交失败，然后用“去掉附件只发文字”：应沿用原编号 id6。
      await store.addPickedFiles([
        _StreamOnlyFile('b.png', chunks: [pixel], allowReadBytes: true),
      ], computers);
      await store.submit(computers, appVersion: '1.2.3 (4)');
      final beforeTextOnly = store.submissionId;
      shouldFail = false;
      await store.submit(computers, appVersion: '1.2.3 (4)', textOnly: true);
      expect(store.done, isNotNull);
      expect(recorded.last.url.path, '/v1/feedback/$beforeTextOnly');
      final finalBody = FeedbackSubmission.fromJson(jsonDecode(utf8.decode(recorded.last.body)));
      expect(finalBody.files, isNull);
    });

    test('文字已收到但附件没传完时，重试只补传剩余附件，沿用同一编号', () async {
      useRealNetwork();
      final desk = await FakeDesk.start();
      desk.logs = LogData(data: base64Encode(_gzipLog(['{"a":1}'])), truncated: false);
      final computers = await pairAll([desk]);
      final store = computers.feedback..prepareForOpen(computers, const FeedbackSeed(page: 'settings'));
      final recorded = <_RecordedRequest>[];
      var full = true;
      store
        ..useHttpClient(
          () => _FakeHttpClient(
            (request) async => full && request.url.path.contains('/files/')
                ? _jsonResponse(507, {'error': 'StorageFull'})
                : _jsonResponse(201),
            recorded,
          ),
        )
        ..setText('文字先到');
      final id = store.submissionId;
      await store.submit(computers, appVersion: '1.2.3 (4)');
      expect(store.failure!.textAlreadyReceived, isTrue);
      expect(store.remainingUploadCount, 1);
      // 文字已经收下，不能再改。
      store.setText('改了');
      expect(store.text, '文字先到');

      full = false;
      await store.submit(computers, appVersion: '1.2.3 (4)');
      expect(store.done, isNotNull);
      final [text, failed, retried] = [for (final request in recorded) request.url.path];
      expect(text, '/v1/feedback/$id');
      expect(failed, startsWith('/v1/feedback/$id/files/'));
      expect(retried, failed);
    });
  });
}
