import 'dart:async';

import 'message_input.dart';
import 'vault.dart';

/// 各台电脑上没发出的话，按电脑和会话分开，写到磁盘上。
class Drafts {
  Drafts._(this._vault, this._all);

  static Future<Drafts> load(Vault vault) async => Drafts._(vault, await vault.drafts());

  final Vault _vault;
  final Map<String, Map<String, Draft>> _all;
  Timer? _saving;

  /// 一个输入框的内容，改动会自动保存，清空后删除。[id] 是会话 ID，新建页用固定的名字。
  MessageInput controller(String hostId, String id) {
    final saved = _all[hostId]?[id];
    final input = MessageInput(text: saved?.text, partners: saved?.partners ?? const []);
    return input..addListener(() {
      final draft = (text: input.text, partners: input.partners);
      final drafts = _all[hostId] ??= {};
      // 移动光标也会通知。
      if (draft.text.isEmpty ? !drafts.containsKey(id) : draft == drafts[id]) return;
      draft.text.isEmpty ? drafts.remove(id) : drafts[id] = draft;
      _changed();
    });
  }

  Draft? of(String hostId, String id) => _all[hostId]?[id];

  /// 撤销归档时放回去。
  void restore(String hostId, String id, Draft draft) {
    (_all[hostId] ??= {})[id] = draft;
    _changed();
  }

  /// 只保留 [keep] 认可的会话。
  void prune(String hostId, bool Function(String id) keep) {
    final drafts = _all[hostId];
    if (drafts == null || drafts.keys.every(keep)) return;
    drafts.removeWhere((id, _) => !keep(id));
    _changed();
  }

  /// 删除一台电脑的全部草稿。
  void forget(String hostId) {
    if (_all.remove(hostId) != null) save();
  }

  /// 停下打字后再写，不必每个字都写一次磁盘。
  void _changed() {
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 300), save);
  }

  /// 还没写的立即写，App 切到后台后可能随时被系统结束。
  void flush() {
    if (_saving?.isActive ?? false) save();
  }

  void save() {
    _saving?.cancel();
    unawaited(_vault.saveDrafts(_all));
  }
}
