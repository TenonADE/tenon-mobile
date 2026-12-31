import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:tenon_protocol/tenon_protocol.dart';

import 'message_input.dart';
import 'outbox.dart';
import 'uploads.dart';
import 'vault.dart';

/// Git 面板停在哪个仓库，和各仓库没提交的说明。原样作为页面状态带回去，不进待发队列。
typedef GitDrafts = Map<String, Object>;

/// 草稿和待发队列按电脑公钥、会话 ID 分开。移入和移出队列只写一次，不留下两份。
class Drafts {
  Drafts._(this._vault);

  static Future<Drafts> load(Vault vault) async {
    final drafts = Drafts._(vault);
    for (final host in (await vault.drafts()).entries) {
      for (final entry in host.value.entries) {
        final key = (host.key, entry.key);
        final value = entry.value;
        if (value is String) {
          drafts._all[key] = (text: value, partners: const [], mentions: const []);
        } else {
          final json = value as Map<String, dynamic>;
          if (json['text'] case final String text) {
            drafts._all[key] = (
              text: text,
              partners: [for (final ref in json['partners']) PartnerRef.fromJson(ref)],
              mentions: readMentions(json),
            );
          }
          if (json['git'] case {'repo': String repo, 'drafts': Map<String, Object?> texts}) {
            drafts._git[key] = {'repo': repo, 'drafts': texts.cast<String, String>()};
          }
          drafts._boxes[key] = Outbox.fromJson(json, entry.key);
        }
      }
    }
    return drafts;
  }

  final Vault _vault;
  final _all = <(String, String), Draft>{};
  final _git = <(String, String), GitDrafts>{};
  final _boxes = <(String, String), Outbox>{};
  Timer? _saving;
  Future<void>? _writes;

  Outbox box(String hostId, String id) => _boxes[(hostId, id)] ??= Outbox();
  bool queued(String hostId, String id) => _boxes[(hostId, id)]?.items.isNotEmpty ?? false;

  MessageInput controller(String hostId, String id) {
    final key = (hostId, id);
    final saved = _all[key];
    final input = MessageInput(
      text: saved?.text,
      partners: saved?.partners ?? const [],
      mentions: saved?.mentions ?? const [],
    );
    return input..addListener(() {
      final draft = input.draft;
      final empty = draft.text.isEmpty && draft.mentions.isEmpty;
      if (empty ? !_all.containsKey(key) : draft == _all[key]) return;
      empty ? _all.remove(key) : _all[key] = draft;
      changed();
    });
  }

  /// 已传好的附件只记 ID。长文字转成的附件别处没有原文，电脑又只留没发出的附件几天，所以一直留着原文。
  /// 重启后重新确认一遍，还在电脑上的不会再传。
  void bindUploads(Uploads uploads, Outbox box) {
    uploads.files.addAll(box.files);
    uploads.addListener(() {
      final files = uploads.savedFiles;
      if (listEquals(files, box.files)) return;
      box.files = files;
      changed();
    });
    unawaited(uploads.resume());
  }

  /// 网页版的其他标签页增减了排队的消息。这一页还照旧的发，会发出已经移除的，要先重新载入。
  Future<bool> outdated() async {
    await _writes;
    final saved = {
      for (final MapEntry(key: hostId, value: chats) in (await _vault.drafts()).entries)
        for (final MapEntry(key: id, value: chat) in chats.entries)
          if (chat case {'queue': final List<Object?> queue})
            for (final item in queue) (hostId, id, (item! as Map)['id']),
    };
    return !setEquals(saved, {
      for (final MapEntry(key: (hostId, id), value: box) in _boxes.entries)
        for (final item in box.items) (hostId, id, item.id),
    });
  }

  GitDrafts? gitDrafts(String hostId, String id) => _git[(hostId, id)];

  void saveGitDrafts(String hostId, String id, String repo, Map<String, String> drafts) {
    final key = (hostId, id);
    if (drafts.isEmpty) {
      if (_git.remove(key) == null) return;
    } else {
      _git[key] = {'repo': repo, 'drafts': drafts};
    }
    changed();
  }

  // 工作台草稿也在切到后台时一起落盘。编辑中的版本号和正文必须一起恢复。
  Map<String, dynamic>? note(String hostId, String key) {
    final saved = _all[(hostId, 'workbench:draft:$key')];
    return saved == null ? null : jsonDecode(saved.text) as Map<String, dynamic>;
  }

  void saveNote(String hostId, String key, Map<String, Object?>? value) {
    final id = (hostId, 'workbench:draft:$key');
    if (value == null) {
      _all.remove(id);
    } else {
      _all[id] = (text: jsonEncode(value), partners: const [], mentions: const []);
    }
    changed();
  }

  Draft? of(String hostId, String id) => _all[(hostId, id)];

  void restore(String hostId, String id, Draft draft) {
    _all[(hostId, id)] = draft;
    changed();
  }

  /// 移除或归档只清普通草稿。原电脑和会话重新列出时接着处理排队的内容。
  void prune(String hostId, bool Function(String id) keep) {
    final before = _all.length + _boxes.length + _git.length;
    bool remove((String, String) key, Object _) => key.$1 == hostId && !keep(key.$2) && !queued(hostId, key.$2);
    _all.removeWhere(remove);
    _boxes.removeWhere(remove);
    _git.removeWhere((key, _) => key.$1 == hostId && !keep(key.$2));
    if (before != _all.length + _boxes.length + _git.length) changed();
  }

  /// 会话永久删除时，强制清理对应的草稿、待发队列和 Git 草稿。
  void dropSessions(String hostId, Set<String> ids, {String topicPrefix = r'$topic:'}) {
    final before = _all.length + _boxes.length + _git.length;
    bool matches((String, String) key, Object _) =>
        key.$1 == hostId &&
        (ids.contains(key.$2) ||
            (key.$2.startsWith(topicPrefix) && ids.contains(key.$2.substring(topicPrefix.length))));
    _all.removeWhere(matches);
    _boxes.removeWhere(matches);
    _git.removeWhere(matches);
    if (before != _all.length + _boxes.length + _git.length) changed();
  }

  void forget(String hostId) {
    prune(hostId, (_) => false);
    flush();
  }

  void changed() {
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 300), save);
  }

  void flush() {
    if (_saving?.isActive ?? false) save();
  }

  /// 立即截取当前状态，串行写入，防止较早的草稿写入覆盖新队列。
  Future<void> save() {
    _saving?.cancel();
    final data = <String, Map<String, Object>>{};
    for (final key in {..._all.keys, ..._boxes.keys, ..._git.keys}) {
      final draft = _all[key];
      final box = _boxes[key];
      final git = _git[key];
      if (git == null && draft == null && (box == null || box.empty)) continue;
      final host = data[key.$1] ??= {};
      host[key.$2] =
          git == null && draft != null && draft.partners.isEmpty && draft.mentions.isEmpty && (box == null || box.empty)
          ? draft.text
          : {
              if (draft != null) ...{
                'text': draft.text,
                'partners': draft.partners,
                if (draft.mentions.isNotEmpty) 'mentions': draft.mentions,
              },
              'git': ?git,
              ...?box?.toJson(),
            };
    }
    final json = jsonEncode(data);
    final write = _writes?.then((_) => _vault.saveDrafts(json)) ?? _vault.saveDrafts(json);
    _writes = write.catchError((Object _) {});
    final pending = _writes;
    return write.whenComplete(() {
      if (_writes == pending) _writes = null;
    });
  }
}
