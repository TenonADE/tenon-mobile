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
    this.card,
    this.sent,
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

  /// 从哪条回复的卡片发出。正在发时由卡片显示进度，没被收下就留在队列里。
  final String? card;
  Command? sent;

  Command command(
    String sessionId,
    String? turnId,
    String? runtime, {
    String? peer,
    bool questionSkipping = false,
    String? deviceId,
  }) {
    assert(turnId == null || !startsTodo);
    final skipQuestions = questionSkipping && answers == null ? <String>[?skips] : null;
    final ids = files.isEmpty ? null : [for (final file in files) file.id];
    final refs = partners.isEmpty ? null : partners;
    final local = {
      for (final m in mentions)
        if (m.kind == null && m.peerId == null) m.id: m.title,
    };
    final remote = [
      for (final m in mentions)
        if (m.peerId case final peer?) RemoteSessionReferencesItem(peerId: peer, sessionId: m.id, title: m.title),
    ];
    final resources = [
      for (final m in mentions)
        if (m.kind case final kind?)
          ResourceReference(
            pluginId: 'workbench',
            kind: kind,
            id: m.id,
            title: m.title,
            card: m.pinned ? true : null,
            source: m.remoteFrom(deviceId) ? ResourceSource(deviceId: m.deviceId!, name: m.deviceName!) : null,
            start: m.startsTodo ? true : null,
          ),
    ];
    return turnId == null
        ? SendTurn(
            sessionId: sessionId,
            text: text,
            partners: refs,
            references: local.isEmpty ? null : local.keys.toList(),
            referenceTitles: local.isEmpty ? null : local,
            remoteReferences: remote.isEmpty ? null : remote,
            resourceReferences: resources.isEmpty ? null : resources,
            attachments: ids,
            answers: answers?.answers,
            skipQuestions: skipQuestions,
            config: runtimeId == runtime && peerId == peer ? config : null,
          )
        : SteerTurn(
            sessionId: sessionId,
            turnId: turnId,
            text: text,
            partners: refs,
            references: local.isEmpty ? null : local.keys.toList(),
            referenceTitles: local.isEmpty ? null : local,
            remoteReferences: remote.isEmpty ? null : remote,
            resourceReferences: resources.isEmpty ? null : resources,
            attachments: ids,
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
    if (direct) 'direct': true,
    'card': ?card,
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
    sent: _readSent(json['sent'], sessionId),
    direct: json['direct'] == true,
    card: json['card'],
  );
}

// 旧队列还保存了已发出、回执未确认的原命令。保留请求 ID 和正文，避免重复发送。
Command? _readSent(Map<String, dynamic>? command, String sessionId) {
  if (command == null) return null;
  if (command['sessionId'] != sessionId) throw const FormatException('Invalid queued request');
  if (command['resourceReferences'] case final List refs) {
    final kept = refs.where((r) => r['pluginId'] != 'workbench' || r['kind'] != 'note').toList();
    if (kept.length != refs.length) {
      command = {...command}..remove('resourceReferences');
      if (kept.isNotEmpty) command['resourceReferences'] = kept;
    }
  }
  return switch (command['type']) {
    'Handoff' => Handoff.fromJson(command),
    'SendTurn' => SendTurn.fromJson(command),
    'SteerTurn' => SteerTurn.fromJson(command),
    _ => throw const FormatException('Invalid queued request'),
  };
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
