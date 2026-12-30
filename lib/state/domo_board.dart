import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'computer.dart';

/// 一个 Domo 的任务账本，读协调插件的 `board` 视图。任务面板和输入框共用一份，有人看时才订阅。
class DomoBoard extends ChangeNotifier {
  DomoBoard(this._host, this._sessionId);

  final Computer _host;
  final String _sessionId;
  Object? _transport;
  int _read = 0;

  /// 能读到账本的插件，读不到时为 null。
  String? plugin;
  List<PluginViewItem>? items;

  /// 读取失败的原因。
  String? error;

  /// 插件的版本太旧，视图不是列表。
  bool outdated = false;

  Iterable<PluginViewItem> group(String id) => (items ?? const []).where((item) => item.group == id);

  @override
  void addListener(VoidCallback listener) {
    final first = !hasListeners;
    super.addListener(listener);
    if (!first) return;
    _host.addListener(_connect);
    _host.client.viewChanged.addListener(_changed);
    _connect();
  }

  @override
  void removeListener(VoidCallback listener) {
    final watched = hasListeners;
    super.removeListener(listener);
    if (!watched || hasListeners) return;
    _host.removeListener(_connect);
    _host.client.viewChanged.removeListener(_changed);
    _leave();
  }

  GetPluginView _command(bool subscribe) =>
      GetPluginView(pluginId: plugin!, viewId: 'board', sessionId: _sessionId, subscribe: subscribe);

  Future<void> invoke(String itemId, String actionId) async {
    // 用户确认期间可能断线，此时面板已退订。
    final pluginId = plugin;
    if (pluginId == null) throw const Disconnected();
    await _host.client.request<PluginActionResult>(
      InvokePluginAction(
        pluginId: pluginId,
        actionId: actionId,
        viewId: 'board',
        itemId: itemId,
        sessionId: _sessionId,
        values: const {},
      ),
    );
  }

  void _connect() {
    final info = _host.coordinator;
    final session = _host.find(_sessionId, on: _host)?.session;
    final id =
        _host.status == ConnectionStatus.open &&
            _host.client.supports((f) => f.plugins) &&
            info != null &&
            session?.plugins?.any((b) => b.pluginId == info.manifest.id) == true &&
            (info.manifest.contributes.panels?.any((p) => p.id == 'board') == true || info.manifest.id == 'super-agent')
        ? info.manifest.id
        : null;
    if (_transport == _host.client.transport && plugin == id) return;
    _leave();
    _transport = _host.client.transport;
    plugin = id;
    if (id != null) load();
  }

  void _leave() {
    if (plugin != null && _transport == _host.client.transport) {
      _host.client.request<PluginView>(_command(false)).ignore();
    }
    _read++;
    _transport = null;
    plugin = null;
    items = null;
    error = null;
    outdated = false;
  }

  void _changed() {
    final change = _host.client.viewChanged.value;
    if (plugin != null && change?.pluginId == plugin && change?.sessionId == _sessionId && change?.viewId == 'board') {
      load();
    }
  }

  Future<void> load() async {
    final read = ++_read;
    try {
      final PluginView(:content) = await _host.client.request<PluginView>(_command(true));
      if (read != _read) return;
      items = content is PluginListView ? content.items : null;
      outdated = items == null;
      error = null;
    } on Exception catch (failure) {
      if (read != _read) return;
      items = null;
      error = '$failure';
    }
    notifyListeners();
  }
}
