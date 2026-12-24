import 'dart:async';

import 'package:flutter/widgets.dart';

import 'vault.dart';

/// 各台电脑上没发出的文字，按电脑和会话分开，写到磁盘上。
class Drafts {
  Drafts._(this._vault, this._all);

  static Future<Drafts> load(Vault vault) async => Drafts._(vault, await vault.drafts());

  final Vault _vault;
  final Map<String, Map<String, String>> _all;
  Timer? _saving;

  /// 一个输入框的内容，改动会自动保存，清空后删除。[id] 是会话 ID，新建页用固定的名字。
  TextEditingController controller(String hostId, String id) {
    final controller = TextEditingController(text: _all[hostId]?[id]);
    return controller..addListener(() {
      final text = controller.text;
      final drafts = _all[hostId] ??= {};
      // 移动光标也会通知。
      if (text == (drafts[id] ?? '')) return;
      text.isEmpty ? drafts.remove(id) : drafts[id] = text;
      _changed();
    });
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
