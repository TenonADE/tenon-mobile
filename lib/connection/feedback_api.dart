import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tenon_protocol/tenon_protocol.dart';

/// 官方反馈服务地址，构建或调试时可用 `--dart-define=TENON_FEEDBACK_URL=...` 覆盖。
const defaultFeedbackUrl = String.fromEnvironment(
  'TENON_FEEDBACK_URL',
  defaultValue: 'https://feedback.tenon.fans',
);

/// 反馈服务返回或网络层抛出的错误。
class FeedbackApiException implements Exception {
  const FeedbackApiException({this.statusCode, this.code, this.retryAfterSeconds, this.cause});

  final int? statusCode;
  final String? code;
  final int? retryAfterSeconds;
  final Object? cause;

  bool get rateLimited => code == 'RateLimited' || statusCode == 429;
  bool get tooLarge => code == 'TooLarge' || statusCode == 413;
  bool get storageFull => code == 'StorageFull' || statusCode == 507;
  bool get invalid => code == 'Invalid' || statusCode == 400;
  bool get notFound => code == 'NotFound' || statusCode == 404;

  @override
  String toString() => code ?? (statusCode != null ? 'HTTP $statusCode' : '${cause ?? 'NetworkError'}');
}

/// 单向提交反馈的 HTTP 客户端：先提交文字清单，再流式逐个上传附件。
class FeedbackApi {
  FeedbackApi({
    Uri? baseUrl,
    http.Client Function()? createClient,
    this.submitTimeout = const Duration(seconds: 30),
    this.uploadResponseTimeout = const Duration(seconds: 60),
  }) : baseUrl = baseUrl ?? Uri.parse(defaultFeedbackUrl),
       _createClient = createClient ?? http.Client.new;

  final Uri baseUrl;
  final http.Client Function() _createClient;
  final Duration submitTimeout;
  final Duration uploadResponseTimeout;

  /// 提交反馈文字和附件清单。同一 [id] 重试时服务端按 200 去重。
  Future<void> submitText(String id, FeedbackSubmission submission) async {
    final client = _createClient();
    try {
      final uri = _endpoint('v1/feedback/$id');
      final response = await client
          .put(
            uri,
            headers: const {'content-type': 'application/json; charset=utf-8'},
            body: utf8.encode(jsonEncode(submission.toJson())),
          )
          .timeout(submitTimeout);
      if (response.statusCode == 200 || response.statusCode == 201) return;
      throw _parseError(response.statusCode, response.body, response.headers);
    } on FeedbackApiException {
      rethrow;
    } on Exception catch (error) {
      throw FeedbackApiException(cause: error);
    } finally {
      client.close();
    }
  }

  /// 流式上传单个附件，通过 `sink.addStream` 保留背压，不把大文件整份读入内存，并携带 `Content-Length`。
  Future<void> uploadFile(
    String id,
    FeedbackFile file,
    Stream<List<int>> Function() openStream, {
    void Function(int sent, int total)? onProgress,
  }) async {
    final client = _createClient();
    try {
      final uri = _endpoint('v1/feedback/$id/files/${file.id}');
      final request = http.StreamedRequest('PUT', uri)
        ..contentLength = file.size
        ..headers['content-type'] = 'application/octet-stream';

      // StreamedRequest 必须先发起 send 再往 sink 写入；通过 addStream 让网络背压传导到源流。
      final responseFuture = client.send(request);
      var sent = 0;
      final counted = openStream().where((chunk) => chunk.isNotEmpty).map((chunk) {
        sent += chunk.length;
        onProgress?.call(sent > file.size ? file.size : sent, file.size);
        return chunk;
      });
      try {
        await request.sink.addStream(counted);
        await request.sink.close();
      } on Object catch (error) {
        try {
          await request.sink.close();
        } on Object {
          // 忽略关闭时的二次异常，保留真实读取错误。
        }
        // 吸收可能伴随的传输错误，避免未捕获异常。
        unawaited(responseFuture.then<void>((_) {}, onError: (_) {}));
        throw FeedbackApiException(cause: error);
      }

      final streamed = await responseFuture.timeout(uploadResponseTimeout);
      final body = await streamed.stream.bytesToString().timeout(uploadResponseTimeout);
      if (streamed.statusCode == 200 || streamed.statusCode == 201) return;
      throw _parseError(streamed.statusCode, body, streamed.headers);
    } on FeedbackApiException {
      rethrow;
    } on Exception catch (error) {
      throw FeedbackApiException(cause: error);
    } finally {
      client.close();
    }
  }

  Uri _endpoint(String path) {
    final base = baseUrl.toString().replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$base/$path');
  }

  static FeedbackApiException _parseError(int statusCode, String body, Map<String, String> headers) {
    String? code;
    try {
      if (jsonDecode(body) case {'error': final String value}) {
        code = value;
      }
    } on FormatException {
      // 非 JSON 错误体按状态码处理。
    }
    final retryAfter = int.tryParse(headers['retry-after'] ?? '');
    return FeedbackApiException(statusCode: statusCode, code: code, retryAfterSeconds: retryAfter);
  }
}
