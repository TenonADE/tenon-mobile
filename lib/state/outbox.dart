import 'package:tenon_protocol/tenon_protocol.dart';

import 'batch_draft.dart';
import 'message_input.dart';
import 'uploads.dart';

/// 已提交的输入。只有电脑明确拒绝了原命令，才可以用同一个 ID 改发另一种命令。
class Queued {
  Queued({
    required this.id,
    required this.text,
    required this.files,
    required this.partners,
    this.mentions = const [],
    this.answers,
    this.skips,
    this.runtimeId,
    this.peerId,
    this.config,
    this.direct = false,
    this.sent,
    this.retry,
  });

  final String id;
  final String text;
  final List<UploadFile> files;
  final List<PartnerRef> partners;
  final List<SessionMention> mentions;
  bool get startsTodo => mentions.any((m) => m.startsTodo);
  bool get needsSteerReferences => partners.isNotEmpty || mentions.any((m) => m.kind == null);
  final BatchDraft? answers;
  final String? skips;
  final String? runtimeId;
  final String? peerId;
  final SessionConfig? config;

  /// 空闲时直接发送，确认前输入框仍显示原文。
  bool direct;
  Command? sent;
  // 明确拒收的队列消息仍可编辑。同一轮次重试时复用整条命令。
  Command? retry;

  Command command(
    String sessionId,
    String? turnId,
    String? runtime, {
    String? peer,
    bool questionSkipping = false,
    Map<SessionMention, ResourceSource> sources = const {},
  }) {
    assert(turnId == null || !startsTodo);
    final skipQuestions = questionSkipping && answers == null ? <String>[?skips] : null;
    final message = composeMessage(
      (text: text, partners: partners, mentions: mentions),
      [for (final file in files) file.id],
      sources: sources,
    );
    return turnId == null
        ? SendTurn(
            sessionId: sessionId,
            text: text,
            partners: message.partners,
            references: message.references,
            remoteReferences: message.remoteReferences,
            resourceReferences: message.resourceReferences,
            attachments: message.attachments,
            answers: answers?.answers,
            skipQuestions: skipQuestions,
            config: runtimeId == runtime && peerId == peer ? config : null,
          )
        : SteerTurn(
            sessionId: sessionId,
            turnId: turnId,
            text: text,
            partners: message.partners,
            references: message.references,
            remoteReferences: message.remoteReferences,
            resourceReferences: message.resourceReferences,
            attachments: message.attachments,
            answers: answers?.answers,
            skipQuestions: skipQuestions,
          );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'text': text,
    'files': files,
    'partners': partners,
    if (mentions.isNotEmpty) 'mentions': mentions,
    'answers': ?answers?.answers,
    'skips': ?skips,
    'runtimeId': ?runtimeId,
    'peerId': ?peerId,
    'config': ?config,
    'sent': ?sent,
    'retry': ?retry,
    if (direct) 'direct': true,
  };

  factory Queued.fromJson(Map<String, dynamic> json, String sessionId) => Queued(
    id: json['id'],
    text: json['text'],
    files: readFiles(json['files']),
    mentions: readMentions(json),
    partners: [for (final ref in json['partners']) PartnerRef.fromJson(ref)],
    answers: readAnswers(json['answers']),
    skips: json['skips'],
    runtimeId: json['runtimeId'],
    peerId: json['peerId'],
    config: json['config'] == null ? null : SessionConfig.fromJson(json['config']),
    retry: switch (json['retry']) {
      {'type': 'SendTurn', 'sessionId': final id} when id == sessionId => SendTurn.fromJson(json['retry']),
      {'type': 'SteerTurn', 'sessionId': final id} when id == sessionId => SteerTurn.fromJson(json['retry']),
      null => null,
      _ => throw const FormatException('Invalid queued retry'),
    },
    sent: switch (json['sent']) {
      {'type': 'Handoff', 'sessionId': final id} when id == sessionId => Handoff.fromJson(json['sent']),
      {'type': 'SendTurn', 'sessionId': final id} when id == sessionId => SendTurn.fromJson(json['sent']),
      {'type': 'SteerTurn', 'sessionId': final id} when id == sessionId => SteerTurn.fromJson(json['sent']),
      null => null,
      _ => throw const FormatException('Invalid queued request'),
    },
    direct: json['direct'] == true,
  );
}

List<UploadFile> readFiles(List? files) => [for (final file in files ?? const []) UploadFile.fromJson(file)];

BatchDraft? readAnswers(Object? saved) {
  if (saved == null) return null;
  final answers = QuestionBatchAnswers.fromJson(saved);
  return BatchDraft.of(answers.itemId, answers.results);
}

/// 一次写入整个会话的队列和退回输入框的附件、回答。正文由 Drafts 一起保存。
class Outbox {
  Outbox();
  Outbox.fromJson(Map<String, dynamic> json, String sessionId)
    : paused = json['paused'] == true,
      files = readFiles(json['files']),
      answers = readAnswers(json['answers']) {
    for (final item in json['queue'] ?? const []) {
      items.add(Queued.fromJson(item, sessionId));
    }
  }

  final items = <Queued>[];
  bool paused = false;
  List<UploadFile> files = [];
  BatchDraft? answers;

  bool get empty => items.isEmpty && files.isEmpty && answers == null;

  Map<String, Object?> toJson() => {
    if (items.isNotEmpty) 'queue': items,
    if (paused) 'paused': true,
    if (files.isNotEmpty) 'files': files,
    'answers': ?answers?.answers,
  };
}
