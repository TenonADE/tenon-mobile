import 'dart:async';

import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';

typedef UsageComputer = ({String id, String name, bool online, PluginPanels? panels});
typedef UsagePost = void Function(Map<String, Object?> message);

/// 一个已打开的用量页。每次连上电脑都分配新通道，消息不能跨连接重发。
class UsageHosts {
  UsageHosts(this.post, this.locale);

  final UsagePost post;
  final OpenPluginPanelLocale locale;
  final _slots = <String, _Slot>{};
  int _next = 0;

  void sync(List<UsageComputer> hosts) {
    var changed = false;
    for (final id in _slots.keys.toList()) {
      if (hosts.any((host) => host.id == id)) continue;
      _slots.remove(id)?.dispose();
      changed = true;
    }
    for (final host in hosts) {
      final old = _slots[host.id];
      if (old != null && old.host.panels == host.panels && old.host.online == host.online) {
        if (old.host.name != host.name) {
          old.host = host;
          changed = true;
        }
        continue;
      }
      old?.dispose();
      final slot = _slots[host.id] = _Slot(this, host);
      if (host.online && host.panels != null) unawaited(slot.start());
      changed = true;
    }
    if (changed) _publish();
  }

  void _publish() => post({
    'type': 'hosts',
    'hosts': [
      for (final slot in _slots.values)
        {'id': slot.host.id, 'name': slot.host.name, 'icon': '', 'status': slot.status, 'channel': ?slot.channel},
    ],
  });

  /// 网页只可查询和取消用量扫描。价格和页面状态由查看设备自己维护。
  Future<void> receive(Map<String, Object?> message) async {
    final channel = message['channel'];
    if (channel is! int) return;
    final slot = _slots.values.where((slot) => slot.channel == channel).firstOrNull;
    final stream = slot?.stream;
    if (message['type'] == 'received') {
      if (stream != null) slot!.panels.credit(stream, 1);
      return;
    }
    if (message case {'type': 'send', 'id': final int id, 'payload': final Map payload}) {
      var sent = false;
      if (stream != null && (payload['type'] == 'query' || payload['type'] == 'cancel')) {
        try {
          await slot!.panels.send(stream, payload);
          sent = slot.channel == channel;
        } on Exception {
          // 新连接会重新读全量。旧通道待答的请求仍须结束。
        }
      }
      post({'type': 'sent', 'id': id, if (!sent) 'error': 'Unavailable'});
    }
  }

  void dispose() {
    for (final slot in _slots.values) {
      slot.dispose();
    }
    _slots.clear();
  }
}

class _Slot {
  _Slot(this.owner, this.host)
    : status = !host.online
          ? 'offline'
          : host.panels == null
          ? 'outdated'
          : 'opening';

  final UsageHosts owner;
  UsageComputer host;
  PluginPanels get panels => host.panels!;
  String status;
  int? channel;
  String? stream;
  StreamSubscription<Message>? _sub;
  int _generation = 0;

  Future<void> start() async {
    _sub = panels.events.listen(_event);
    try {
      final result = await panels.watch(true);
      if (_sub == null || _generation != 0) return;
      _plugin(result.plugins.where((p) => p.manifest.id == 'usage').firstOrNull);
    } on Exception {
      if (_sub != null) _reset('failed');
    }
  }

  void _event(Message message) {
    switch (message) {
      case PluginUpdated(pluginId: 'usage', :final plugin):
        _plugin(plugin);
      case PluginPanelData(:final streamId, :final payload) when streamId == stream:
        owner.post({'type': 'message', 'channel': channel, 'payload': payload});
      case StreamEnd(:final streamId) when streamId == stream:
        stream = null;
        _reset('failed');
      default:
        break;
    }
  }

  void _plugin(PluginInfo? plugin) {
    if (plugin == null || plugin.builtin != true || !plugin.enabled) return _reset('disabled');
    final entry = plugin.manifest.contributes.pages?.where((v) => v.id == 'usage').firstOrNull?.entry;
    if (entry != 'ui/multi-host.html') return _reset('outdated');
    if (status == 'ready' || status == 'opening' && _generation > 0) return;
    status = 'opening';
    owner._publish();
    unawaited(_open(++_generation));
  }

  Future<void> _open(int generation) async {
    try {
      final opened = await panels.open(OpenPluginPanel(pluginId: 'usage', viewId: 'usage', locale: owner.locale));
      if (generation != _generation) {
        panels.close(opened.streamId);
        return;
      }
      stream = opened.streamId;
      channel = ++owner._next;
      status = 'ready';
      owner._publish();
      // 收到网页已处理的回执后逐条补回，限制尚未解压的批数。
      panels.credit(opened.streamId, 4);
    } on Exception {
      if (generation == _generation) _reset('failed');
    }
  }

  void _reset(String next) {
    _generation++;
    if (stream case final id?) panels.close(id);
    stream = null;
    channel = null;
    status = next;
    if (_sub != null) owner._publish();
  }

  void dispose() {
    if (_sub == null) return;
    unawaited(_sub!.cancel());
    _sub = null;
    _reset('offline');
    panels.watch(false).ignore();
  }
}
