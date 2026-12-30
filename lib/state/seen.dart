import 'dart:async';

import 'package:tenon_protocol/tenon_protocol.dart';

import 'vault.dart';

/// 用户在这台手机上看过的结果，按电脑和会话分开，写到磁盘上。
///
/// 记的是看到的最近一轮的状态和时间，任一项不同就是新的结果。
class Seen {
  Seen._(this._vault, this._all);

  static Future<Seen> load(Vault vault) async => Seen._(vault, await vault.seen());

  final Vault _vault;
  final Map<String, Map<String, String>> _all;

  bool contains(String hostId, ActivitySummary activity) => _all[hostId]?[activity.sessionId] == _mark(activity);

  /// 返回撤销操作。用户在撤销前又看过新一轮时，保留新的记录。
  void Function() add(String hostId, ActivitySummary activity) {
    final known = _all[hostId] ??= {};
    final id = activity.sessionId;
    final before = known[id];
    known[id] = _mark(activity);
    _save();
    return () {
      if (!contains(hostId, activity)) return;
      if (before == null) {
        known.remove(id);
      } else {
        known[id] = before;
      }
      _save();
    };
  }

  /// 读到一台电脑的列表后调用。第一次读到时，已有的结果都算看过；之后只清理不再列出的。
  void listed(String hostId, Iterable<ActivitySummary> activities) {
    final known = _all[hostId];
    if (known == null) {
      _all[hostId] = {for (final activity in activities) activity.sessionId: _mark(activity)};
    } else {
      final ids = {for (final activity in activities) activity.sessionId};
      if (known.keys.every(ids.contains)) return;
      known.removeWhere((id, _) => !ids.contains(id));
    }
    _save();
  }

  void forget(String hostId) {
    if (_all.remove(hostId) != null) _save();
  }

  static String _mark(ActivitySummary activity) => '${activity.status?.value}@${activity.updatedAt}';

  void _save() => unawaited(_vault.saveSeen(_all));
}
