import 'dart:async';

import 'package:flutter/foundation.dart';

import 'tasks.dart';
import 'vault.dart';

/// 首页在这台设备上的显示设置，改动后立即写到磁盘。
class ViewSettings extends ChangeNotifier {
  ViewSettings._(this._vault, Map<String, Object?> saved)
    : _activity = saved['activity'] == true,
      _computer = saved['computer'] as String?,
      _sidebar = saved['sidebar'] != false,
      _range = RecentRange.values.asNameMap()[saved['range']] ?? RecentRange.today,
      _folded = {...?(saved['folded'] as List?)?.cast<String>()},
      _desktop = {...?(saved['desktop'] as List?)?.cast<String>()};

  static Future<ViewSettings> load(Vault vault) async => ViewSettings._(vault, await vault.view());

  final Vault _vault;
  bool _activity;
  String? _computer;
  bool _sidebar;
  RecentRange _range;
  final Set<String> _folded;
  final Set<String> _desktop;

  /// 显示状态视图，否则按项目。
  bool get activity => _activity;
  set activity(bool value) {
    _activity = value;
    _save();
  }

  /// 只显示这台电脑的 ID，为 null 时显示全部，见 `Computers.shown`。
  String? get computer => _computer;
  set computer(String? value) {
    _computer = value;
    _save();
  }

  /// 平板横屏时显示侧栏，否则只剩图标栏。
  bool get sidebar => _sidebar;
  set sidebar(bool value) {
    _sidebar = value;
    _save();
  }

  RecentRange get range => _range;
  set range(RecentRange value) {
    _range = value;
    _save();
  }

  /// 收起的电脑、项目和分组。
  bool folded(String key) => _folded.contains(key);

  void toggle(String key) {
    if (!_folded.remove(key)) _folded.add(key);
    _save();
  }

  /// 用桌面视图打开的产物，切换版本后仍有效。
  bool desktop(String hostId, String artifactId) => _desktop.contains('$hostId/$artifactId');

  void setDesktop(String hostId, String artifactId, bool value) {
    final key = '$hostId/$artifactId';
    if (!(value ? _desktop.add(key) : _desktop.remove(key))) return;
    // 产物可能在别处删掉，只留最近的。
    if (_desktop.length > 200) _desktop.remove(_desktop.first);
    _save();
  }

  void _save() {
    unawaited(
      _vault.saveView({
        'activity': _activity,
        'computer': ?_computer,
        'sidebar': _sidebar,
        'range': _range.name,
        'folded': [..._folded],
        if (_desktop.isNotEmpty) 'desktop': [..._desktop],
      }),
    );
    notifyListeners();
  }
}
