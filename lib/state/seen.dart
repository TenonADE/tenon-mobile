import 'dart:async';

import 'package:tenon_protocol/tenon_protocol.dart';

import 'vault.dart';

/// 用户在这台手机上看过的结果，按电脑和会话分开，写到磁盘上。
///
/// 记的是离开会话时最近一轮的状态和时间，任一项不同就是新的结果。
class Seen {
  Seen._(this._vault, this._all);

  static Future<Seen> load(Vault vault) async => Seen._(vault, await vault.seen());

  final Vault _vault;
  final Map<String, Map<String, String>> _all;

  bool contains(String hostId, ActivitySummary activity) => _all[hostId]?[activity.sessionId] == _mark(activity);

  void add(String hostId, ActivitySummary activity) {
    if (contains(hostId, activity)) return;
    (_all[hostId] ??= {})[activity.sessionId] = _mark(activity);
    _save();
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
