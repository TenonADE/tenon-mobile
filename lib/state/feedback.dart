import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../connection/dial.dart';
import '../connection/feedback_api.dart';
import 'computer.dart';
import 'computers.dart';
import 'feedback_platform.dart';
import 'picture.dart';

/// 反馈文本与联系方式的字数上限，与协议一致。
const feedbackMaxTextLength = 10000;
const feedbackMaxContactLength = 200;
const _maxContextFieldLength = 200;

/// 图片转换读取的保护阈值，避免误把超大文件整份读入内存。
const _maxImageTransformBytes = 30 * 1024 * 1024;
const _memoryStreamChunkSize = 64 * 1024;

/// 打开反馈页时由入口带入的上下文。
class FeedbackSeed {
  const FeedbackSeed({this.computerId, this.page, this.errorCode, this.harness});

  final String? computerId;
  final String? page;
  final String? errorCode;
  final String? harness;

  bool get isEmpty => computerId == null && page == null && errorCode == null && harness == null;
}

/// 选中的反馈附件（图片或录屏）。大录屏仅保留流打开器，不把内容整份读入内存。
class FeedbackAttachment {
  FeedbackAttachment({
    required this.id,
    required this.kind,
    required this.name,
    required this.size,
    required this.openStream,
    this.thumbnailBytes,
  });

  final String id;
  final FeedbackFileKind kind;
  final String name;
  final int size;
  final Stream<List<int>> Function() openStream;

  /// 图片附件的预览字节（<= 10 MB），视频为 null。
  final Uint8List? thumbnailBytes;

  bool uploaded = false;
  bool failed = false;

  FeedbackAttachment withNewId() => FeedbackAttachment(
    id: newUuid(),
    kind: kind,
    name: name,
    size: size,
    openStream: openStream,
    thumbnailBytes: thumbnailBytes,
  );

  FeedbackFile toProtocol() => FeedbackFile(id: id, kind: kind, name: name, size: size);
}

/// 从某台电脑拉取到的 gzip 日志缓存。
class FeedbackLogCache {
  FeedbackLogCache({required this.computerId, required this.fileId, required this.bytes, required this.truncated});

  final String computerId;
  final String fileId;
  final Uint8List bytes;
  final bool truncated;

  FeedbackLogCache withNewId() =>
      FeedbackLogCache(computerId: computerId, fileId: newUuid(), bytes: bytes, truncated: truncated);

  FeedbackFile toProtocol() =>
      FeedbackFile(id: fileId, kind: FeedbackFileKind.log, name: 'daemon-logs.jsonl.gz', size: bytes.length);
}

enum FeedbackPhase { fetchingLogs, submittingText, uploadingFile }

/// 提交过程中的实时进度。
class FeedbackProgress {
  const FeedbackProgress({
    required this.phase,
    this.fileIndex = 0,
    this.fileTotal = 0,
    this.fileName,
    this.sentBytes = 0,
    this.totalBytes = 0,
  });

  final FeedbackPhase phase;
  final int fileIndex;
  final int fileTotal;
  final String? fileName;
  final int sentBytes;
  final int totalBytes;

  double? get fraction => totalBytes <= 0 ? null : (sentBytes / totalBytes).clamp(0.0, 1.0);
}

/// 提交失败状态，区分文字未收到和文字已收到但部分附件未传完。
class FeedbackFailure {
  const FeedbackFailure({
    required this.error,
    required this.textAlreadyReceived,
    this.failedFiles = 0,
  });

  final FeedbackApiException error;

  /// 文字已经被服务端收下，后续只需补传剩余附件。
  final bool textAlreadyReceived;

  /// 尚未传完的附件数量。
  final int failedFiles;
}

/// 提交完成的结果摘要。
class FeedbackOutcome {
  const FeedbackOutcome({required this.partial, this.skippedFiles = 0, this.logSkipped = false});

  /// 文字已收到，但用户选择不再补传失败的附件。
  final bool partial;
  final int skippedFiles;

  /// 勾选了附带日志但拉取失败时自动跳过。
  final bool logSkipped;
}

/// 添加附件时可能遇到的问题。
enum FeedbackPickIssueKind {
  tooMany,
  empty,
  unsupportedType,
  imageTooLarge,
  videoTooLarge,
  unreadable,
}

class FeedbackPickIssue {
  const FeedbackPickIssue(this.kind, this.name);

  final FeedbackPickIssueKind kind;
  final String name;
}

class _PlannedUpload {
  _PlannedUpload({required this.file, required this.openStream, this.attachment});

  final FeedbackFile file;
  final Stream<List<int>> Function() openStream;
  final FeedbackAttachment? attachment;
  bool uploaded = false;
  bool failed = false;
}

/// 反馈表单的内存草稿与提交流程。离开页面再回来不丢，重启 App 清空，不落盘。
class FeedbackStore extends ChangeNotifier {
  FeedbackStore({FeedbackApi? api}) : _api = api ?? FeedbackApi();

  FeedbackApi _api;

  /// 仅供测试替换为假 HTTP 客户端。
  @visibleForTesting
  void useApi(FeedbackApi api) => _api = api;

  /// 仅供测试替换为假 HTTP 客户端工厂。
  @visibleForTesting
  void useHttpClient(http.Client Function() createClient, {Uri? baseUrl}) {
    _api = FeedbackApi(baseUrl: baseUrl, createClient: createClient);
  }

  /// 本次提交的客户端 UUID v4，未改内容重试时保持不变，失败后改内容或提交成功后换新。
  String _submissionId = newUuid();
  String get submissionId => _submissionId;

  /// 当前 [_submissionId] 是否已经发出过提交请求（可能已到达服务端但回包丢失）。
  bool _attempted = false;

  String _text = '';
  String get text => _text;

  String _contact = '';
  String get contact => _contact;

  final List<FeedbackAttachment> _attachments = [];
  List<FeedbackAttachment> get attachments => List.unmodifiable(_attachments);

  bool _includeLog = true;
  bool get includeLog => _includeLog;

  String? _logComputerId;
  String? get logComputerId => _logComputerId;

  FeedbackLogCache? _cachedLog;
  FeedbackLogCache? get cachedLog => _cachedLog;

  FeedbackSeed _seed = const FeedbackSeed();
  FeedbackSeed get seed => _seed;

  bool _textSubmitted = false;
  bool get textSubmitted => _textSubmitted;

  bool _submitting = false;
  bool get submitting => _submitting;

  FeedbackProgress? _progress;
  FeedbackProgress? get progress => _progress;

  FeedbackFailure? _failure;
  FeedbackFailure? get failure => _failure;

  FeedbackOutcome? _done;
  FeedbackOutcome? get done => _done;

  List<_PlannedUpload> _planned = const [];
  bool _logSkippedDuringSubmit = false;

  /// 待补传的附件数量（文字已收到但附件失败时）。
  int get remainingUploadCount => _planned.where((item) => !item.uploaded).length;

  /// 当前是否允许用户编辑表单内容。文字已被服务端收下后不能改内容，只能补传或结束。
  bool get editable => !_submitting && !_textSubmitted;

  /// 刚提交完再进来时，自动开始一条新的空白反馈。
  void prepareForOpen(Computers computers, FeedbackSeed? incoming, {bool notify = true}) {
    if (_done != null) {
      reset();
    }
    if (incoming != null && !_textSubmitted) {
      // 有明确的错误或页面来源时更新上下文；保留用户未提交的文字与附件草稿。
      if (incoming.errorCode != null || incoming.harness != null || incoming.computerId != null || _seed.isEmpty) {
        _seed = incoming;
      } else if (incoming.page != null && _seed.errorCode == null) {
        _seed = incoming;
      }
      if (incoming.computerId case final id?) {
        if (computers.all.any((c) => c.host.id == id)) {
          _setLogComputerId(id);
        }
      }
    }
    _ensureLogComputer(computers);
    if (notify) notifyListeners();
  }

  /// 当前选中的日志来源电脑。
  Computer? selectedComputer(Computers computers) {
    if (_logComputerId case final id?) {
      final found = computers.all.where((c) => c.host.id == id).firstOrNull;
      if (found != null) return found;
    }
    return _pickDefaultComputer(computers);
  }

  Computer? _pickDefaultComputer(Computers computers) {
    if (computers.all.isEmpty) return null;
    if (_seed.computerId case final id?) {
      final match = computers.all.where((c) => c.host.id == id).firstOrNull;
      if (match != null) return match;
    }
    if (computers.picked case final picked? when picked.status == ConnectionStatus.open) {
      return picked;
    }
    return computers.all.where((c) => c.canExportLogs).firstOrNull ??
        computers.all.where((c) => c.status == ConnectionStatus.open).firstOrNull ??
        computers.all.first;
  }

  void _ensureLogComputer(Computers computers) {
    if (_logComputerId != null && computers.all.any((c) => c.host.id == _logComputerId)) return;
    _setLogComputerId(_pickDefaultComputer(computers)?.host.id);
  }

  void _setLogComputerId(String? id) {
    if (_logComputerId == id) return;
    _rotateIdsIfAttempted();
    _logComputerId = id;
    if (_cachedLog?.computerId != id) _cachedLog = null;
  }

  /// 上一次提交尝试失败后，若用户修改了表单内容，换用新的提交编号及附件编号，避免服务端按旧编号忽略改动或冲突。
  void _rotateIdsIfAttempted() {
    if (!_attempted || _textSubmitted) return;
    _attempted = false;
    _submissionId = newUuid();
    for (var i = 0; i < _attachments.length; i++) {
      _attachments[i] = _attachments[i].withNewId();
    }
    if (_cachedLog case final log?) {
      _cachedLog = log.withNewId();
    }
  }

  void setText(String value) {
    if (!editable || value == _text) return;
    _rotateIdsIfAttempted();
    _text = value;
    notifyListeners();
  }

  void setContact(String value) {
    if (!editable || value == _contact) return;
    _rotateIdsIfAttempted();
    _contact = value;
    notifyListeners();
  }

  /// 返回 false 表示已有 8 个附件，需先移除 1 个才能开启日志。
  bool setIncludeLog(bool value, Computers computers) {
    if (!editable) return false;
    if (value && _attachments.length >= feedbackMaxFiles && (selectedComputer(computers)?.canExportLogs ?? false)) {
      return false;
    }
    if (_includeLog == value) return true;
    _rotateIdsIfAttempted();
    _includeLog = value;
    notifyListeners();
    return true;
  }

  void selectLogComputer(String computerId) {
    if (!editable || _logComputerId == computerId) return;
    _setLogComputerId(computerId);
    notifyListeners();
  }

  void removeAttachment(FeedbackAttachment item) {
    if (!editable) return;
    final index = _attachments.indexOf(item);
    if (index == -1) return;
    _attachments.removeAt(index);
    _rotateIdsIfAttempted();
    notifyListeners();
  }

  /// 当前还能再添加的用户附件数。勾选且能取到日志时为日志预留 1 个名额。
  int maxUserAttachments(Computers computers) {
    final reserveLog = _includeLog && (selectedComputer(computers)?.canExportLogs ?? false);
    return reserveLog ? feedbackMaxFiles - 1 : feedbackMaxFiles;
  }

  /// 校验并加入选中的照片或录屏文件。录屏不整份读入内存，超过 50 MB 直接提示剪短。
  Future<List<FeedbackPickIssue>> addPickedFiles(List<PlatformFile> pickedFiles, Computers computers) async {
    if (!editable) return const [];
    final issues = <FeedbackPickIssue>[];
    final added = <FeedbackAttachment>[];
    final limit = maxUserAttachments(computers);
    for (final picked in pickedFiles) {
      if (_attachments.length + added.length >= limit) {
        issues.add(FeedbackPickIssue(FeedbackPickIssueKind.tooMany, picked.name));
        break;
      }
      final (:attachment, :issue) = await _prepareOne(picked);
      if (attachment != null) added.add(attachment);
      if (issue != null) issues.add(issue);
    }
    if (added.isNotEmpty) {
      _rotateIdsIfAttempted();
      _attachments.addAll(added);
      notifyListeners();
    }
    return issues;
  }

  Future<({FeedbackAttachment? attachment, FeedbackPickIssue? issue})> _prepareOne(PlatformFile picked) async {
    final name = picked.name.isEmpty ? 'attachment' : picked.name;
    int? size;
    try {
      size = picked.lengthSync() ?? await picked.length();
    } on Exception {
      return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.unreadable, name));
    }
    if (size == null) return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.unreadable, name));
    if (size <= 0) return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.empty, name));

    Uint8List head;
    try {
      head = await _readHeaderBytes(picked, size: size);
    } on Exception {
      return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.unreadable, name));
    }
    if (head.isEmpty) return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.empty, name));

    final detected = _detectFeedbackMedia(name, head);
    if (detected == null) {
      return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.unsupportedType, name));
    }

    if (detected == _DetectedMedia.video) {
      final maxVideo = feedbackMaxFileBytes[FeedbackFileKind.video]!;
      if (size > maxVideo) {
        return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.videoTooLarge, name));
      }
      return (
        attachment: FeedbackAttachment(
          id: newUuid(),
          kind: FeedbackFileKind.video,
          name: name,
          size: size,
          openStream: () => _openFileStream(picked),
        ),
        issue: null,
      );
    }

    // 图片：<= 10 MB 的 PNG/JPEG/WebP 直接保留原图；HEIC 或超 10 MB 的先尝试转换压缩。
    final maxImage = feedbackMaxFileBytes[FeedbackFileKind.image]!;
    if (size > _maxImageTransformBytes) {
      return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.imageTooLarge, name));
    }
    Uint8List bytes;
    try {
      bytes = await picked.readAsBytes();
    } on Exception {
      return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.unreadable, name));
    }
    if (bytes.isEmpty) return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.empty, name));

    var finalName = name;
    var finalBytes = bytes;
    final nativeAllowed = detected == _DetectedMedia.image && bytes.length <= maxImage;
    if (!nativeAllowed) {
      final converted = await shrinkPicture(name, bytes);
      final convertedKind = _detectFeedbackMedia(converted.name, converted.bytes.take(16).toList());
      if (convertedKind != _DetectedMedia.image) {
        return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.unsupportedType, name));
      }
      if (converted.bytes.length > maxImage) {
        return (attachment: null, issue: FeedbackPickIssue(FeedbackPickIssueKind.imageTooLarge, name));
      }
      finalName = converted.name;
      finalBytes = converted.bytes;
    }

    return (
      attachment: FeedbackAttachment(
        id: newUuid(),
        kind: FeedbackFileKind.image,
        name: finalName,
        size: finalBytes.length,
        thumbnailBytes: finalBytes,
        openStream: () => _chunkedBytes(finalBytes),
      ),
      issue: null,
    );
  }

  /// 从电脑拉取最近 24 小时日志并缓存（gzip 原始字节，不解压）。
  Future<FeedbackLogCache?> fetchLogs(Computer computer, {bool force = false}) async {
    if (!force && _cachedLog?.computerId == computer.host.id) return _cachedLog;
    if (!computer.canExportLogs) return null;
    final result = await computer.client.request<LogData>(const ReadLogs());
    final bytes = base64Decode(result.data);
    final maxLog = feedbackMaxFileBytes[FeedbackFileKind.log]!;
    if (bytes.isEmpty || bytes.length > maxLog) {
      _cachedLog = null;
      return null;
    }
    final cache = FeedbackLogCache(
      computerId: computer.host.id,
      fileId: _cachedLog?.computerId == computer.host.id ? _cachedLog!.fileId : newUuid(),
      bytes: bytes,
      truncated: result.truncated,
    );
    _cachedLog = cache;
    notifyListeners();
    return cache;
  }

  /// 读取并在后台 isolate 限量解压最后一段日志，用于提交前预览。
  Future<({String text, bool trimmed, bool truncated, int sizeBytes})> previewLogs(Computer computer) async {
    final log = await fetchLogs(computer);
    if (log == null) {
      return (text: '', trimmed: false, truncated: false, sizeBytes: 0);
    }
    final preview = await previewGzipLog(log.bytes);
    return (text: preview.text, trimmed: preview.trimmed, truncated: log.truncated, sizeBytes: log.bytes.length);
  }

  /// 自动附带的上下文对象（各字段裁至协议 200 字以内）。
  FeedbackContext? buildContext(Computers computers) {
    final computer = selectedComputer(computers);
    final page = _clip(_seed.page, _maxContextFieldLength);
    final errorCode = _clip(_seed.errorCode, _maxContextFieldLength);
    final connection = _clip(computer == null ? null : feedbackConnectionCode(computer), _maxContextFieldLength);
    final daemonVersion = _clip(computer?.daemonVersion, _maxContextFieldLength);
    final harness = _clip(_seed.harness, _maxContextFieldLength);
    if (page == null && errorCode == null && connection == null && daemonVersion == null && harness == null) {
      return null;
    }
    return FeedbackContext(
      page: page,
      errorCode: errorCode,
      connection: connection,
      daemonVersion: daemonVersion,
      harness: harness,
    );
  }

  /// 是否满足提交条件。
  bool get canSubmit {
    if (_submitting) return false;
    if (_textSubmitted) return remainingUploadCount > 0;
    final trimmed = _text.trim();
    return trimmed.isNotEmpty &&
        trimmed.runes.length <= feedbackMaxTextLength &&
        _contact.trim().runes.length <= feedbackMaxContactLength;
  }

  /// 提交反馈。先发文字再逐个流式传附件；重试时沿用同一个 [submissionId] 和附件 ID。
  /// [textOnly] 为 true 时去掉附件和日志只发文字（仅在文字尚未提交时有效）。
  Future<void> submit(Computers computers, {required String appVersion, bool textOnly = false}) async {
    if (_submitting) return;
    if (textOnly && !_textSubmitted) {
      _attachments.clear();
      _includeLog = false;
      _cachedLog = null;
    }
    if (!canSubmit) return;

    _submitting = true;
    _failure = null;
    notifyListeners();

    try {
      if (!_textSubmitted) {
        _logSkippedDuringSubmit = false;
        final planned = <_PlannedUpload>[
          for (final item in _attachments)
            _PlannedUpload(file: item.toProtocol(), openStream: item.openStream, attachment: item),
        ];

        final computer = selectedComputer(computers);
        if (_includeLog && computer != null && computer.canExportLogs && planned.length < feedbackMaxFiles) {
          _progress = const FeedbackProgress(phase: FeedbackPhase.fetchingLogs);
          notifyListeners();
          try {
            final log = await fetchLogs(computer);
            if (log != null) {
              planned.add(
                _PlannedUpload(file: log.toProtocol(), openStream: () => _chunkedBytes(log.bytes)),
              );
            }
          } on Exception {
            // 取不到日志不阻断文字和其他附件的提交。
            _logSkippedDuringSubmit = true;
          }
        }

        final contact = _contact.trim();
        final submission = FeedbackSubmission(
          text: _text.trim(),
          contact: contact.isEmpty ? null : contact,
          client: FeedbackClient(
            platform: currentFeedbackPlatform(),
            version: appVersion.trim().isEmpty ? 'unknown' : appVersion.trim(),
            os: currentOsVersion(),
          ),
          context: buildContext(computers),
          files: planned.isEmpty ? null : [for (final item in planned) item.file],
        );

        _progress = const FeedbackProgress(phase: FeedbackPhase.submittingText);
        notifyListeners();

        // 发出即记为已尝试；若失败后用户修改了表单，会换新编号避免被服务端按旧编号忽略。
        _attempted = true;
        await _api.submitText(_submissionId, submission);
        _textSubmitted = true;
        _planned = planned;
      }

      await _uploadRemainingFiles();
    } on FeedbackApiException catch (error) {
      _failure = FeedbackFailure(error: error, textAlreadyReceived: false);
      _progress = null;
      _submitting = false;
      notifyListeners();
    }
  }

  Future<void> _uploadRemainingFiles() async {
    final total = _planned.length;
    FeedbackApiException? firstError;
    for (var i = 0; i < total; i++) {
      final item = _planned[i];
      if (item.uploaded) continue;
      item.failed = false;
      item.attachment?.failed = false;
      _progress = FeedbackProgress(
        phase: FeedbackPhase.uploadingFile,
        fileIndex: i + 1,
        fileTotal: total,
        fileName: item.file.name,
        sentBytes: 0,
        totalBytes: item.file.size,
      );
      notifyListeners();

      try {
        await _api.uploadFile(
          _submissionId,
          item.file,
          item.openStream,
          onProgress: (sent, size) {
            _progress = FeedbackProgress(
              phase: FeedbackPhase.uploadingFile,
              fileIndex: i + 1,
              fileTotal: total,
              fileName: item.file.name,
              sentBytes: sent,
              totalBytes: size,
            );
            notifyListeners();
          },
        );
        item.uploaded = true;
        item.attachment?.uploaded = true;
      } on FeedbackApiException catch (error) {
        item.failed = true;
        item.attachment?.failed = true;
        firstError ??= error;
        // 存储已满或限流时不必继续打无意义的请求。
        if (error.storageFull || error.rateLimited) break;
      }
    }

    final remaining = remainingUploadCount;
    _progress = null;
    _submitting = false;
    if (remaining == 0) {
      final logSkipped = _logSkippedDuringSubmit;
      reset();
      _done = FeedbackOutcome(partial: false, logSkipped: logSkipped);
    } else {
      _failure = FeedbackFailure(
        error: firstError ?? const FeedbackApiException(),
        textAlreadyReceived: true,
        failedFiles: remaining,
      );
    }
    notifyListeners();
  }

  /// 文字已收到但附件失败时，用户选择不再上传剩余附件，结束本次反馈并清空草稿。
  void finishWithoutRemainingFiles() {
    if (_submitting || !_textSubmitted) return;
    final skipped = remainingUploadCount;
    final logSkipped = _logSkippedDuringSubmit;
    reset();
    _done = FeedbackOutcome(partial: skipped > 0, skippedFiles: skipped, logSkipped: logSkipped);
    notifyListeners();
  }

  /// 清空草稿并准备新的反馈（换新的客户端 UUID v4）。
  void reset() {
    _submissionId = newUuid();
    _attempted = false;
    _text = '';
    _contact = '';
    _attachments.clear();
    _includeLog = true;
    _cachedLog = null;
    _seed = const FeedbackSeed();
    _textSubmitted = false;
    _submitting = false;
    _progress = null;
    _failure = null;
    _done = null;
    _planned = const [];
    _logSkippedDuringSubmit = false;
  }

  /// 从“已收到”页面点“再写一条”。
  void startAnother() {
    reset();
    notifyListeners();
  }
}

enum _DetectedMedia { image, convertibleImage, video }

/// 按文件头魔数和后缀识别反馈附件类型（区分 HEIC 图片和 MP4/MOV 视频）。
_DetectedMedia? _detectFeedbackMedia(String name, List<int> head) {
  if (head.length >= 8 &&
      head[0] == 0x89 &&
      head[1] == 0x50 &&
      head[2] == 0x4E &&
      head[3] == 0x47 &&
      head[4] == 0x0D &&
      head[5] == 0x0A &&
      head[6] == 0x1A &&
      head[7] == 0x0A) {
    return _DetectedMedia.image;
  }
  if (head.length >= 3 && head[0] == 0xFF && head[1] == 0xD8 && head[2] == 0xFF) {
    return _DetectedMedia.image;
  }
  if (head.length >= 12 &&
      head[0] == 0x52 &&
      head[1] == 0x49 &&
      head[2] == 0x46 &&
      head[3] == 0x46 &&
      head[8] == 0x57 &&
      head[9] == 0x45 &&
      head[10] == 0x42 &&
      head[11] == 0x50) {
    return _DetectedMedia.image;
  }
  // WebM (EBML header)
  if (head.length >= 4 && head[0] == 0x1A && head[1] == 0x45 && head[2] == 0xDF && head[3] == 0xA3) {
    return _DetectedMedia.video;
  }
  // ISO Base Media File Format (MP4 / MOV / HEIC / AVIF)
  if (head.length >= 12 && head[4] == 0x66 && head[5] == 0x74 && head[6] == 0x79 && head[7] == 0x70) {
    final brand = String.fromCharCodes(head.sublist(8, 12)).toLowerCase();
    const imageBrands = {'heic', 'heix', 'hevc', 'hevx', 'heim', 'heis', 'mif1', 'msf1', 'avif', 'avis'};
    if (imageBrands.contains(brand)) return _DetectedMedia.convertibleImage;
    return _DetectedMedia.video;
  }
  // 其他常见静态图格式（GIF / BMP / TIFF / HEIC 后缀），交给 shrinkPicture 转成 JPEG/PNG。
  if (head.length >= 4 && String.fromCharCodes(head.take(4)) == 'GIF8') {
    return _DetectedMedia.convertibleImage;
  }
  if (head.length >= 2 && head[0] == 0x42 && head[1] == 0x4D) {
    return _DetectedMedia.convertibleImage;
  }
  if (RegExp(r'\.(heic|heif|avif|bmp|tiff?|gif)$', caseSensitive: false).hasMatch(name)) {
    return _DetectedMedia.convertibleImage;
  }
  return null;
}

/// 仅读取文件前 16 字节用于类型识别，不把大录屏读进内存。
Future<Uint8List> _readHeaderBytes(PlatformFile file, {required int size}) async {
  try {
    final buffer = <int>[];
    await for (final chunk in file.readAsByteStream()) {
      buffer.addAll(chunk);
      if (buffer.length >= 16) break;
    }
    return Uint8List.fromList(buffer.take(16).toList());
  } on NoSuchMethodError {
    // 兼容仅实现 readAsBytes 的测试替身；大文件不会走到这里。
    if (size > _maxImageTransformBytes) rethrow;
    final bytes = await file.readAsBytes();
    return Uint8List.sublistView(bytes, 0, min(16, bytes.length));
  }
}

Stream<List<int>> _openFileStream(PlatformFile file) async* {
  await for (final chunk in file.readAsByteStream()) {
    yield chunk;
  }
}

Stream<List<int>> _chunkedBytes(Uint8List bytes) async* {
  for (var offset = 0; offset < bytes.length; offset += _memoryStreamChunkSize) {
    final end = min(offset + _memoryStreamChunkSize, bytes.length);
    yield Uint8List.sublistView(bytes, offset, end);
  }
}

/// 格式化文件大小（给普通用户看）。
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(bytes < 10 * 1024 ? 1 : 0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// 电脑连接方式对应的协议上下文代码。
String feedbackConnectionCode(Computer computer) => switch (computer.status) {
  ConnectionStatus.open => switch (computer.client.transport) {
    Transport.direct when computer.viaTailscale => 'tailscale',
    Transport.direct => 'direct',
    Transport.assist => 'assist',
    Transport.webrtc => 'webrtc',
    Transport.relay when computer.client.ordinary => 'relay_ordinary',
    Transport.relay when computer.client.relayTier == RelayTier.full => 'relay_full',
    Transport.relay => 'relay',
    null => 'open',
  },
  ConnectionStatus.connecting => 'connecting',
  ConnectionStatus.reconnecting => 'reconnecting',
  ConnectionStatus.untrusted => 'untrusted',
  ConnectionStatus.incompatible => 'incompatible',
};

String? _clip(String? value, int limit) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  if (trimmed.runes.length <= limit) return trimmed;
  return String.fromCharCodes(trimmed.runes.take(limit));
}
