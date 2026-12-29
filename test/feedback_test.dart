import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/connection/feedback_api.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/feedback.dart';
import 'package:tenon_mobile/state/feedback_platform.dart';
import 'package:tenon_mobile/ui/connection_notice.dart';
import 'package:tenon_mobile/ui/feedback_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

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

/// 可配置多批返回结果的假文件选择器。
class _SequencePicker extends FilePickerPlatform {
  _SequencePicker(this.batches);

  final List<List<PlatformFile>> batches;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => batches.isEmpty ? const [] : batches.removeAt(0);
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
  _PausedBackpressureClient({
    required this.onFirstChunk,
    required this.resumeSignal,
  });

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

final _uuidV4 = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

void main() {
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
      final hugeVideo = _StreamOnlyFile(
        'long.mp4',
        chunks: [_fakeMp4Bytes(32)],
        reportedSize: 51 * 1024 * 1024,
      );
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

      final uploadFuture = api.uploadFile(
        newUuid(),
        file,
        source,
        onProgress: (sent, _) => progress.add(sent),
      );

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
      await computers.feedback.addPickedFiles([_StreamOnlyFile('hang.mp4', chunks: [mp4])], computers);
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
      await store.addPickedFiles([_StreamOnlyFile('a.png', chunks: [pixel], allowReadBytes: true)], computers);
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
      await store.addPickedFiles([_StreamOnlyFile('b.png', chunks: [pixel], allowReadBytes: true)], computers);
      await store.submit(computers, appVersion: '1.2.3 (4)');
      final beforeTextOnly = store.submissionId;
      shouldFail = false;
      await store.submit(computers, appVersion: '1.2.3 (4)', textOnly: true);
      expect(store.done, isNotNull);
      expect(recorded.last.url.path, '/v1/feedback/$beforeTextOnly');
      final finalBody = FeedbackSubmission.fromJson(jsonDecode(utf8.decode(recorded.last.body)));
      expect(finalBody.files, isNull);
    });
  });

  group('反馈页面与端到端流程', () {
    Future<FakeDesk> startDesk(
      WidgetTester tester, {
      String name = '书房的 Mac',
      bool logExport = true,
      String? daemonVersion = '0.9.1',
      LogData? logs,
    }) async => (await tester.runAsync(() async {
      useRealNetwork();
      final desk = await FakeDesk.start(name: name);
      desk
        ..logExport = logExport
        ..daemonVersion = daemonVersion
        ..logs = logs;
      return desk;
    }))!;

    Future<Computers> launch(WidgetTester tester, List<FakeDesk> desks, {bool tablet = false}) async {
      if (tablet) {
        tester.platformDispatcher.localesTestValue = const [Locale('zh')];
        addTearDown(tester.platformDispatcher.clearLocalesTestValue);
        tester.view.physicalSize = const Size(1180 * 2, 820 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
      } else {
        tester.usePhone();
      }
      final computers = await tester.pairWith(desks);
      await tester.pumpWidget(TenonApp(computers));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        computers.dispose();
        for (final desk in desks) {
          await tester.runAsync(desk.host.close);
        }
      });
      await tester.waitFor(() => computers.all.every((c) => c.status == ConnectionStatus.open));
      return computers;
    }

    testWidgets('主流程：从设置进入、填描述、选图片和录屏、预览电脑日志并提交成功', (tester) async {
      final logBytes = _gzipLog(['{"level":"info","msg":"hello"}', '{"level":"error","msg":"boom-line"}']);
      final desk = await startDesk(
        tester,
        logs: LogData(data: base64Encode(logBytes), truncated: true),
      );
      final computers = await launch(tester, [desk]);

      final mp4 = _fakeMp4Bytes(96);
      final originalPicker = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _SequencePicker([
        [
          _StreamOnlyFile('shot.png', chunks: [pixel], allowReadBytes: true),
          _StreamOnlyFile('screen.mp4', chunks: [mp4]),
        ],
      ]);
      addTearDown(() => FilePickerPlatform.instance = originalPicker);

      final recorded = <_RecordedRequest>[];
      computers.feedback.useHttpClient(() => _FakeHttpClient((_) async => _jsonResponse(201), recorded));

      // 从设置首页“此设备”进入“反馈”。
      await tester.tapOn(find.byTooltip('设置'));
      expect(find.text('此设备'), findsOneWidget);
      expect(find.text('反馈'), findsOneWidget);
      await tester.tapOn(find.text('反馈'));
      expect(find.byType(FeedbackPage), findsOneWidget);

      // 展开自动附带信息，确认显示 App 版本、电脑服务版本、所在页面、连接方式。
      final list = find.descendant(of: find.byType(FeedbackPage), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(find.text('附带的设备与连接信息'), 200, scrollable: list);
      await tester.tapOn(find.text('附带的设备与连接信息'));
      await tester.show(find.text('1.2.3 (4)'));
      expect(find.text('0.9.1'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);

      // 回到顶部填写描述并添加附件。
      await tester.drag(list, const Offset(0, 800));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '切换页面时偶尔卡住');
      await tester.pump();

      await tester.tapOn(find.text('添加图片或录屏'));
      await tester.tapOn(find.text('从相册选择'));
      await tester.show(find.text('shot.png'));
      await tester.scrollUntilVisible(find.text('screen.mp4'), 120, scrollable: list);
      expect(find.text('screen.mp4'), findsOneWidget);

      // 预览电脑日志最后一段（通过真实 FakeDesk 的 ReadLogs 取得）。
      await tester.scrollUntilVisible(find.text('预览日志'), 200, scrollable: list);
      expect(find.textContaining('不含对话和命令内容'), findsOneWidget);
      await tester.tapOn(find.text('预览日志'));
      await tester.show(find.textContaining('boom-line'));
      await tester.pumpAndSettle();
      await tester.tapOn(find.text('关闭'));
      await tester.pumpAndSettle();

      // 填写联系方式并提交。
      await tester.scrollUntilVisible(find.text('联系方式（选填）'), 200, scrollable: list);
      await tester.enterText(find.byType(TextField).last, 'user@example.com');
      await tester.pump();
      await tester.scrollUntilVisible(find.text('提交反馈'), 200, scrollable: list);
      await tester.tapOn(find.text('提交反馈'));

      // 展示“已收到”。
      await tester.show(find.text('已收到'));
      expect(find.textContaining('不会有回复'), findsOneWidget);

      // 校验发往假服务的请求：1 次文字 + 3 次附件（图片、录屏、日志 gzip 原样）。
      expect(recorded.length, 4);
      final textReq = recorded[0];
      expect(textReq.method, 'PUT');
      expect(textReq.url.host, 'feedback.tenon.fans');
      expect(textReq.url.pathSegments.take(2), ['v1', 'feedback']);
      final id = textReq.url.pathSegments[2];
      expect(_uuidV4.hasMatch(id), isTrue);

      final submission = FeedbackSubmission.fromJson(jsonDecode(utf8.decode(textReq.body)));
      expect(submission.text, '切换页面时偶尔卡住');
      expect(submission.contact, 'user@example.com');
      expect(submission.client.version, '1.2.3 (4)');
      expect(submission.context?.page, 'settings');
      expect(submission.context?.daemonVersion, '0.9.1');
      expect(submission.files?.length, 3);
      expect(submission.files!.map((f) => f.kind).toList(), [
        FeedbackFileKind.image,
        FeedbackFileKind.video,
        FeedbackFileKind.log,
      ]);

      // 日志附件应为原始 gzip 字节，不解压，且 Content-Length 准确。
      final logUpload = recorded[3];
      expect(logUpload.url.path, '/v1/feedback/$id/files/${submission.files![2].id}');
      expect(logUpload.contentLength, logBytes.length);
      expect(logUpload.body, logBytes);
    });

    testWidgets('失败保留草稿、离开再回来仍在，重试沿用同一个 UUID v4', (tester) async {
      final desk = await startDesk(tester, logExport: false);
      final computers = await launch(tester, [desk]);

      var attempt = 0;
      final recorded = <_RecordedRequest>[];
      computers.feedback.useHttpClient(
        () => _FakeHttpClient((_) async {
          attempt++;
          return attempt == 1 ? _jsonResponse(500, {'error': 'Internal'}) : _jsonResponse(201);
        }, recorded),
      );

      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('反馈'));

      final expectedId = computers.feedback.submissionId;
      expect(_uuidV4.hasMatch(expectedId), isTrue);

      await tester.enterText(find.byType(TextField).first, '第一次提交网络抖动');
      await tester.pump();

      final list = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.text('提交反馈'), 200, scrollable: list);
      await tester.tapOn(find.text('提交反馈'));

      // 失败后保留表单并显示重试提示。
      await tester.show(find.textContaining('发送失败'));
      expect(computers.feedback.text, '第一次提交网络抖动');
      expect(computers.feedback.submissionId, expectedId);

      // 离开页面再回来，未提交的草稿还在内存里。
      await tester.tapOn(find.byTooltip('返回'));
      expect(find.text('此设备'), findsOneWidget);
      await tester.tapOn(find.text('反馈'));
      expect(find.text('第一次提交网络抖动'), findsOneWidget);

      // 重试提交：必须沿用同一个 id。
      await tester.tapOn(find.text('重试'));
      await tester.show(find.text('已收到'));
      expect(recorded.length, 2);
      expect(recorded[0].url.path, '/v1/feedback/$expectedId');
      expect(recorded[1].url.path, '/v1/feedback/$expectedId');
      // 成功后为下一次反馈换新的 id。
      expect(computers.feedback.submissionId, isNot(expectedId));
    });

    testWidgets('文字已收到但附件上传失败时如实提示，重试只补传剩余附件且沿用同一 id', (tester) async {
      final logBytes = _gzipLog(['{"level":"info","msg":"partial-test"}']);
      final desk = await startDesk(tester, logs: LogData(data: base64Encode(logBytes), truncated: false));
      final computers = await launch(tester, [desk]);

      var failFileUpload = true;
      final recorded = <_RecordedRequest>[];
      computers.feedback.useHttpClient(
        () => _FakeHttpClient((req) async {
          if (req.url.path.contains('/files/') && failFileUpload) {
            return _jsonResponse(507, {'error': 'StorageFull'});
          }
          return _jsonResponse(201);
        }, recorded),
      );

      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('反馈'));

      final id = computers.feedback.submissionId;
      await tester.enterText(find.byType(TextField).first, '文字先到，附件空间满');
      await tester.pump();
      final list = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.text('提交反馈'), 200, scrollable: list);
      await tester.tapOn(find.text('提交反馈'));

      // 如实告知文字已收到但附件没传完。
      await tester.show(find.textContaining('反馈文字已收到，但还有 1 个附件没传完'));
      expect(find.textContaining('服务端附件空间已满'), findsOneWidget);
      expect(recorded.length, 2);

      // 再次重试上传附件：不重复发文字，沿用同一 id 和同一 fileId。
      failFileUpload = false;
      await tester.tapOn(find.text('重试上传附件').first);
      await tester.show(find.text('已收到'));

      expect(recorded.length, 3);
      expect(recorded[1].url.path, recorded[2].url.path);
      expect(recorded[2].url.path, startsWith('/v1/feedback/$id/files/'));
    });

    testWidgets('文字失败后可选择“去掉附件只发文字”，沿用同一 id', (tester) async {
      final logBytes = _gzipLog(['{"level":"info","msg":"skip-me"}']);
      final desk = await startDesk(tester, logs: LogData(data: base64Encode(logBytes), truncated: false));
      final computers = await launch(tester, [desk]);

      var first = true;
      final recorded = <_RecordedRequest>[];
      computers.feedback.useHttpClient(
        () => _FakeHttpClient((_) async {
          if (first) {
            first = false;
            return _jsonResponse(413, {'error': 'TooLarge'});
          }
          return _jsonResponse(201);
        }, recorded),
      );

      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('反馈'));

      final id = computers.feedback.submissionId;
      await tester.enterText(find.byType(TextField).first, '去掉附件再试');
      await tester.pump();
      final list = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.text('提交反馈'), 200, scrollable: list);
      await tester.tapOn(find.text('提交反馈'));

      await tester.show(find.text('去掉附件只发文字'));
      await tester.tapOn(find.text('去掉附件只发文字'));
      await tester.show(find.text('已收到'));

      expect(recorded.length, 2);
      expect(recorded[0].url.path, '/v1/feedback/$id');
      expect(recorded[1].url.path, '/v1/feedback/$id');
      final secondSubmission = FeedbackSubmission.fromJson(jsonDecode(utf8.decode(recorded[1].body)));
      expect(secondSubmission.files, isNull);
    });

    testWidgets('离线、旧版和取消勾选日志均不阻断提交，多台电脑可切换日志来源', (tester) async {
      final oldDesk = await startDesk(tester, name: '旧电脑', logExport: false);
      final newDesk = await startDesk(
        tester,
        name: '新电脑',
        logExport: true,
        logs: LogData(data: base64Encode(_gzipLog(['{"from":"new-desk"}'])), truncated: false),
      );
      final computers = await launch(tester, [oldDesk, newDesk]);

      final recorded = <_RecordedRequest>[];
      computers.feedback.useHttpClient(() => _FakeHttpClient((_) async => _jsonResponse(201), recorded));

      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('反馈'));

      // 默认优先挑支持 logExport 的“新电脑”，切到“旧电脑”则提示版本较旧不影响提交。
      final list = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.text('日志来源'), 200, scrollable: list);
      expect(find.text('新电脑'), findsOneWidget);
      await tester.tapOn(find.text('日志来源'));
      await tester.tapOn(find.text('旧电脑'));
      await tester.show(find.textContaining('旧电脑 版本较旧，不支持导出日志，不影响提交'));

      // 切回“新电脑”但取消勾选“附带电脑日志”，不应发 ReadLogs。
      await tester.tapOn(find.text('日志来源'));
      await tester.tapOn(find.text('新电脑'));
      await tester.tapOn(find.byType(Switch));
      await tester.pump();

      await tester.drag(list, const Offset(0, 500));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '不带日志提交');
      await tester.pump();
      await tester.scrollUntilVisible(find.text('提交反馈'), 200, scrollable: list);
      await tester.tapOn(find.text('提交反馈'));
      await tester.show(find.text('已收到'));

      expect(newDesk.commands.whereType<ReadLogs>(), isEmpty);
      expect(recorded.length, 1);
    });

    testWidgets('从对话错误提示和连接失败提示进入，自动带上错误码、电脑与 Agent', (tester) async {
      final desk = await startDesk(tester);
      desk
        ..runtimes = [runtime('r', harness: 'claude')]
        ..sessions = [session('s', title: '测试对话')]
        ..items['s'] = [
          user('m1', '你好'),
          const ErrorItem(id: 'e1', status: 'error', message: '模型返回超时', retryable: false),
        ];

      tester.usePhone();
      final computers = await tester.openChat([desk], find.text('模型返回超时'));

      // 对话内错误卡旁有轻量“反馈”按钮，点击直接进入反馈页并带上错误码与 Agent。
      final feedbackBtn = find.text('反馈');
      expect(feedbackBtn, findsOneWidget);
      await tester.tapOn(feedbackBtn);
      expect(find.byType(FeedbackPage), findsOneWidget);

      final list = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.text('附带的设备与连接信息'), 200, scrollable: list);
      await tester.tapOn(find.text('附带的设备与连接信息'));
      await tester.show(find.text('session_error'));
      expect(find.text('Claude'), findsOneWidget);
      expect(find.text('对话'), findsOneWidget);

      // 返回并先模拟普通重连（无 failure）：ConnectionNotice 不显示“反馈”按钮。
      await tester.tapOn(find.byTooltip('返回'));
      await tester.runAsync(() async {
        desk.cut();
      });
      await tester.waitFor(() => computers.all.single.buffering);
      expect(find.byType(ConnectionNotice), findsNothing);
      await tester.waitOffline();
      expect(find.byType(ConnectionNotice), findsOneWidget);
      expect(computers.all.single.client.failure, isNull);
      expect(find.descendant(of: find.byType(ConnectionNotice), matching: find.text('反馈')), findsNothing);

      // 彻底关闭主机，重连拨号真正失败产生 failure 后才显示“反馈”并带上错误码。
      await tester.runAsync(() async {
        await desk.host.close();
        for (final socket in desk.host.sockets) {
          await socket.close();
        }
      });
      await tester.waitFor(() => computers.all.single.client.failure != null);
      final noticeFeedback = find.descendant(of: find.byType(ConnectionNotice), matching: find.text('反馈'));
      await tester.show(noticeFeedback);
      await tester.tapOn(noticeFeedback);
      expect(find.byType(FeedbackPage), findsOneWidget);
      expect(computers.feedback.seed.errorCode, computers.all.single.client.failure!.name);
      expect(computers.feedback.seed.computerId, computers.all.single.host.id);
    });

    testWidgets('平板横屏在设置左栏点“反馈”，右侧自然显示反馈页', (tester) async {
      final desk = await startDesk(tester);
      await launch(tester, [desk], tablet: true);

      await tester.tapOn(find.byTooltip('设置'));
      await tester.tapOn(find.text('反馈'));
      expect(find.byType(FeedbackPage), findsOneWidget);
      expect(tester.getRect(find.byType(FeedbackPage)).left, 320);
    });
  });
}
