import 'dart:async';

import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';

enum PanelProblem { offline, ordinary, outdated, disabled, remote, failed }

PanelProblem? panelProblem(ConnectionStatus status, DaemonClient client, {required bool remote}) {
  if (remote) return PanelProblem.remote;
  if (status == ConnectionStatus.incompatible) return PanelProblem.outdated;
  if (status != ConnectionStatus.open) return PanelProblem.offline;
  if (client.ordinary) return PanelProblem.ordinary;
  if (client.panels == null) return PanelProblem.outdated;
  return null;
}

/// 旧请求插件忽略 basic 并直接推送桌面列表，必须在打开通道前拦下。
bool _basicRequests(String version) {
  final parts = RegExp(r'^(\d+)\.(\d+)\.\d+$').firstMatch(version);
  if (parts == null) return false;
  final major = int.tryParse(parts[1]!);
  final minor = int.tryParse(parts[2]!);
  return (major ?? 0) > 0 || major == 0 && (minor ?? 0) >= 2;
}

/// 一次连接上的一个对话面板。插件、对话和通道由 App 指定，网页只能传入该面板允许的 payload。
class SessionPanel {
  SessionPanel(this.panels, this.command, this.accepts, this.changed, this.post);

  final PluginPanels panels;
  final OpenPluginPanel command;
  final bool Function(Map<String, Object?>) accepts;
  final void Function(PanelProblem?) changed;
  final void Function(Map<String, Object?>) post;
  StreamSubscription<Message>? _subscription;
  int _generation = 0;
  String? _stream;
  String? cwd;
  String? endReason;
  bool _opening = false;
  bool _ready = false;
  int _pending = 0;

  Future<void> start() async {
    _subscription = panels.events.listen(_event);
    try {
      final list = await panels.watch();
      if (_generation != 0) return;
      _plugin(list.plugins.where((p) => p.manifest.id == command.pluginId).firstOrNull, entering: true);
    } on Exception {
      if (_generation == 0) _reset(PanelProblem.failed);
    }
  }

  void _event(Message event) {
    switch (event) {
      case PluginUpdated(:final pluginId, :final plugin) when pluginId == command.pluginId:
        _plugin(plugin);
      case PluginPanelData(:final streamId, :final payload) when streamId == _stream:
        _pending++;
        post({'type': 'message', 'payload': payload});
      case StreamEnd(:final streamId, :final reason) when streamId == _stream:
        endReason = reason;
        _stream = null;
        _reset(PanelProblem.failed);
      default:
        break;
    }
  }

  /// 用时才启动的插件，上次失败后由打开面板重新启动。之后再失败就停下，等用户重试。
  void _plugin(PluginInfo? plugin, {bool entering = false}) {
    if (plugin == null || plugin.builtin != true || plugin.manifest.id != command.pluginId) {
      return _reset(PanelProblem.outdated);
    }
    if (!plugin.enabled || plugin.status == PluginInfoStatus.disabled) return _reset(PanelProblem.disabled);
    if (plugin.status == PluginInfoStatus.failed && !(entering && plugin.manifest.activation != null)) {
      return _reset(PanelProblem.failed);
    }
    final view = plugin.manifest.contributes.panels?.where((p) => p.id == command.viewId).firstOrNull;
    if (view?.kind != PluginPanelKind.web) return _reset(PanelProblem.outdated);
    if (command.pluginId == 'requests' && !_basicRequests(plugin.manifest.version)) {
      return _reset(PanelProblem.outdated);
    }
    if (_stream != null || _opening) return;
    _opening = true;
    unawaited(_open(++_generation));
  }

  Future<void> _open(int generation) async {
    try {
      final result = await panels.open(command);
      if (generation != _generation) return _release(result.streamId);
      _opening = false;
      _stream = result.streamId;
      if (result.context.sessionId != command.sessionId) return _reset(PanelProblem.failed);
      endReason = null;
      cwd = result.context.cwd;
      if (command.pluginId == 'terminal' && (cwd == null || cwd!.isEmpty)) return _reset(PanelProblem.failed);
      changed(null);
    } on Exception catch (error) {
      if (generation != _generation) return;
      _reset(error is RequestFailed && error.isCode('PeerUnsupported') ? PanelProblem.outdated : PanelProblem.failed);
    }
  }

  Future<void> receive(Map<String, Object?> message) async {
    final stream = _stream;
    if (stream == null) return;
    switch (message) {
      case {'type': 'ready'} when !_ready:
        _ready = true;
        panels.credit(stream, 4);
      case {'type': 'received'} when _pending > 0:
        _pending--;
        panels.credit(stream, 1);
      case {'type': 'send', 'id': final int id, 'payload': final Map<String, Object?> payload} when _ready:
        var sent = false;
        if (message.length == 3 && accepts(payload)) {
          try {
            await panels.send(stream, payload);
            sent = true;
          } on Exception {
            // 连接已换时，旧回复不能交给新页面。
          }
        }
        if (stream == _stream) post({'type': 'sent', 'id': id, if (!sent) 'error': 'Unavailable'});
    }
  }

  void failed() => _reset(PanelProblem.failed);

  void _reset(PanelProblem? problem) {
    _generation++;
    _opening = _ready = false;
    _pending = 0;
    if (_stream case final id?) _release(id);
    _stream = null;
    if (problem != null) changed(problem);
  }

  // 只有用户在终端菜单里明确关闭时，才结束进程。包括晚到的打开结果也只断开显示。
  void _release(String id) => command.pluginId == 'terminal' ? panels.detach(id) : panels.close(id);

  void closeTerminal() {
    if (_stream case final id?) panels.close(id);
    _stream = null;
  }

  void dispose() {
    unawaited(_subscription?.cancel());
    _reset(null);
    panels.unwatch();
  }
}
