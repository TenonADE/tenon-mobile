import 'dart:async';
import 'dart:collection';

import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'usage_cache.dart';
import 'vault.dart';

typedef UsageComputer = ({String id, String name, bool online, PluginPanels? panels});
typedef UsagePost = void Function(Map<String, Object?> message);

/// 由 Computers 持有。页面退出后让已经发出的查询收完，下一页可以接着等。
class UsageHosts {
  UsageHosts(this.vault);
  final Vault vault;
  final _caches = <String, UsageCache>{};
  final _slots = <String, _Slot>{};
  int _next = 0;
  UsagePost? _post;
  late OpenPluginPanelLocale locale;

  void attach(UsagePost post, OpenPluginPanelLocale language) {
    _post = post;
    locale = language;
    _publish();
  }

  void detach(UsagePost post) {
    if (_post != post) return;
    _post = null;
    for (final slot in _slots.values.toList()) {
      slot.detach();
      _closeIdle(slot);
    }
  }

  void _closeIdle(_Slot slot) {
    if (_post == null && slot.loading == null && _slots[slot.host.id] == slot) {
      _slots.remove(slot.host.id);
      slot.dispose();
    }
  }

  Future<void> remove(String id) {
    _slots.remove(id)?.dispose();
    _publish();
    return (_caches.remove(id) ?? UsageCache(vault, id)).remove();
  }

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
      unawaited(slot.start());
      changed = true;
    }
    if (changed) _publish();
  }

  void _publish() => _post?.call({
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
    if (message['type'] == 'received') {
      slot?.received();
      return;
    }
    if (message case {'type': 'send', 'id': final int id, 'payload': final Map payload}) {
      final post = _post;
      var sent = false;
      if (slot != null) {
        try {
          if (payload case {'type': 'query', 'id': final int query, 'since': final int since}) {
            await slot.query(query, since, payload['refresh'] as bool?);
            sent = slot.channel == channel;
          } else if (payload['type'] == 'cancel' && slot.stream != null) {
            await slot.panels.send(slot.stream!, const {'type': 'cancel'});
            sent = true;
          }
        } on Exception {
          // 连接已关闭，结束旧页面的请求。
        }
      }
      if (post == _post) post?.call({'type': 'sent', 'id': id, if (!sent) 'error': 'Unavailable'});
    }
  }

  void dispose() {
    _post = null;
    for (final slot in _slots.values.toList()) {
      slot.dispose();
    }
    _slots.clear();
  }
}

class _Load {
  _Load(this.id, this.since, this.refresh, this.base);
  final int id;
  final int since;
  final bool? refresh;
  final UsageSnapshot? base;
  final blocks = <String, List<String>>{};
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

  late final cache = owner._caches.putIfAbsent(host.id, () => UsageCache(owner.vault, host.id));
  _Load? loading;
  int? _viewer;
  Map<String, Object?>? _scan;
  UsageSnapshot? _displayed;
  bool _delta = false;
  final _out = Queue<Map<String, Object?>>();
  int _credit = 4;

  void detach() {
    _viewer = null;
    _displayed = null;
    _out.clear();
    _credit = 4;
  }

  void received() {
    _credit++;
    _drain();
  }

  void _drain() {
    while (_credit > 0 && _out.isNotEmpty && owner._post != null) {
      _credit--;
      // 小块合起来过 WebView 桥，避免重进时每个日期都要一次往返。
      final payload = _out.removeFirst();
      if (payload['type'] == 'batch') {
        var size = (payload['data'] as String).length;
        final more = <String>[];
        while (_out.isNotEmpty && _out.first['type'] == 'batch' && more.length < 15) {
          final data = _out.first['data'] as String;
          if (size + data.length > 256 * 1024) break;
          size += data.length;
          more.add(data);
          _out.removeFirst();
        }
        if (more.isNotEmpty) payload['more'] = more;
      }
      owner._post!({'type': 'message', 'channel': channel, 'payload': payload});
    }
  }

  void _show(int id, UsageSnapshot snapshot, {List<int>? replace, bool local = false}) {
    _displayed = snapshot;
    // 本地快照带上当时的更新时间。网络响应保留实际的扫描状态，包括取消和读取失败。
    _out.add(
      !local && _scan != null
          ? _scan!
          : {'type': 'scan', 'running': false, 'done': 0, 'total': 0, 'failed': 0, 'at': snapshot.at},
    );
    final dates = snapshot.blocks.keys.toList();
    if (snapshot.days.isNotEmpty) dates.sort((a, b) => int.parse(a).compareTo(int.parse(b)));
    final changed = replace?.toSet();
    for (final day in dates) {
      if (changed != null && !changed.contains(int.parse(day))) continue;
      for (final data in snapshot.blocks[day]!) {
        _out.add({'type': 'batch', 'id': id, 'data': data});
      }
    }
    _out.add({'type': 'done', 'id': id, 'replaceDays': ?replace});
    _drain();
  }

  Future<void> query(int id, int since, bool? refresh) async {
    final saved = cache.value;
    _out.clear();
    _viewer = null;
    if (saved != null && (status == 'offline' || refresh == null && saved.since <= since)) {
      _show(id, saved, local: true);
      return;
    }
    _viewer = id;
    // 页面读本地缓存期间，上一页的请求可能刚好完成。只对页面确实拿到的版本发增量。
    _delta = refresh == true && saved != null && saved == _displayed && saved.since == since;
    if (loading?.since == since) return;
    final load = loading = _Load(++owner._next, since, refresh, saved);
    if (stream != null) await _send(load);
  }

  Future<void> _send(_Load load) async {
    try {
      await panels.send(stream!, {
        'type': 'query',
        'id': load.id,
        'since': load.since,
        'refresh': ?load.refresh,
        'days': load.base?.days ?? const <String, String>{},
      });
    } on Exception {
      if (loading == load) _finish(null);
    }
  }

  void _finish(UsageSnapshot? snapshot, {List<int>? replace}) {
    loading = null;
    if (_viewer case final id?) {
      if (snapshot == null) {
        _out.add({'type': 'error', 'id': id});
        _drain();
      } else {
        _show(id, snapshot, replace: _delta ? replace : null);
      }
    }
    _viewer = null;
    owner._closeIdle(this);
  }

  void _data(Object? payload) {
    if (payload is! Map) return;
    if (payload['type'] == 'scan') {
      _scan = Map<String, Object?>.from(payload);
      if (_viewer != null) {
        _out.add(_scan!);
        _drain();
      }
      return;
    }
    final load = loading;
    if (load == null || payload['id'] != load.id) return;
    switch (payload['type']) {
      case 'blocks':
        for (final block in payload['blocks'] as List) {
          (load.blocks['${block['day']}'] ??= []).add(block['data'] as String);
        }
      case 'batch':
        (load.blocks['full'] ??= []).add(payload['data'] as String);
      case 'error':
        _finish(null);
      case 'done':
        final days = Map<String, String>.from(payload['days'] as Map? ?? {});
        final base = load.base;
        List<int>? replace;
        if (payload['days'] != null && base != null && !base.blocks.containsKey('full')) {
          replace = [];
          for (final day in {...base.days.keys, ...days.keys}) {
            if (days[day] != base.days[day]) {
              replace.add(int.parse(day));
            } else {
              load.blocks[day] = base.blocks[day]!;
            }
          }
        }
        if (!days.keys.every(load.blocks.containsKey)) return _finish(null);
        final at = _scan?['at'] as int?;
        if (at == null && base != null) return _finish(null);
        final snapshot = UsageSnapshot(load.since, at ?? 0, days, load.blocks);
        if (at != null) unawaited(cache.save(snapshot, unchanged: replace?.isEmpty == true));
        _finish(snapshot, replace: replace);
    }
  }

  Future<void> start() async {
    if (status == 'outdated') return;
    await cache.ready;
    if (owner._slots[host.id] != this) return;
    if (cache.value != null) {
      channel = ++owner._next;
      owner._publish();
    }
    if (!host.online) return;
    _sub = panels.events.listen(
      _event,
      onDone: () {
        if (_sub != null) _reset('offline');
      },
    );
    try {
      final result = await panels.watch();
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
        panels.credit(streamId, 1);
        _data(payload);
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
      channel ??= ++owner._next;
      status = 'ready';
      owner._publish();
      panels.credit(opened.streamId, 4);
      if (loading case final load?) await _send(load);
    } on Exception {
      if (generation == _generation) _reset('failed');
    }
  }

  void _reset(String next) {
    _generation++;
    loading = null;
    _scan = null;
    detach();
    if (stream case final id?) panels.close(id);
    stream = null;
    channel = null;
    status = next;
    if (_sub != null) {
      owner._publish();
      owner._closeIdle(this);
    }
  }

  void dispose() {
    if (_sub == null) return;
    unawaited(_sub!.cancel());
    _sub = null;
    _reset('offline');
    panels.unwatch();
  }
}
