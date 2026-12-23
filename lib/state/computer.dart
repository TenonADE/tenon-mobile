import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../connection/dial.dart' as net;
import '../connection/identity.dart';
import 'conversation.dart';
import 'session_activity.dart';
import 'vault.dart';

/// 一台已配对的电脑：连接状态、项目和会话列表。断线时保留上次的列表。
class Computer extends ChangeNotifier {
  Computer(this.host, Identity identity, {required this.onRenamed, required this.nameOf}) {
    client = DaemonClient(
      dial: (cancelled) async {
        final (_, link) = await net.dial(
          host.addresses,
          () => ClientHandshake.reconnect(
            deviceId: host.deviceId,
            publicKey: host.publicKey,
            hello: identity.hello,
            secretKey: identity.secretKey,
          ),
          cancelled: cancelled,
        );
        return link;
      },
      onStatus: _onStatus,
      onListChanged: (list) => switch (list) {
        ListChangedList.projects => _projects.run(),
        ListChangedList.sessions => _sessions.run(),
      },
    )..start();
  }

  PairedHost host;

  /// 电脑改了名称，[host] 已更新，需要保存。
  final void Function() onRenamed;

  /// 按公钥查其他电脑的名称，没和这台手机配对过的查不到。
  final String? Function(String peerId) nameOf;

  /// 发命令、订阅会话都从这里走。
  late final DaemonClient client;

  ConnectionStatus status = ConnectionStatus.connecting;
  List<Project> projects = const [];

  /// 为 null 表示还没读到过列表。
  List<Session>? sessions;

  /// 读取列表失败的原因。
  String? error;

  /// 各会话直属的子助手会话。
  var _subagents = <String, List<String>>{};
  final _activities = <String, SessionActivity>{};
  final _following = <String, void Function()>{};
  final _conversations = <String, Conversation>{};

  late final _projects = _Refresh(() async {
    projects = (await client.request<ListProjectsResult>(const ListProjects(subscribe: true))).projects;
  }, _onRefreshed);
  late final _sessions = _Refresh(() async {
    final result = await client.request<ListSessionsResult>(const ListSessions(subscribe: true));
    sessions = result.sessions;
    _subagents = {};
    for (final Session(:id, :parentSessionId) in result.sessions) {
      if (parentSessionId != null) (_subagents[parentSessionId] ??= []).add(id);
    }
    _follow({for (final session in result.sessions) session.id});
  }, _onRefreshed);

  /// 还没取得运行状态时为 null。子助手等用户处理时，上级任务也算在等。
  SessionStatus? statusOf(Session session) =>
      waitingIn(session.id) ? SessionStatus.waiting : _activities[session.id]?.status;

  /// 这个会话或它的子助手在等用户处理，子助手可以有多层。
  bool waitingIn(String sessionId) =>
      _activities[sessionId]?.status == SessionStatus.waiting || (_subagents[sessionId] ?? const []).any(waitingIn);

  int activeAt(Session session) =>
      max(_activities[session.id]?.activeAt ?? 0, session.updatedAt ?? session.createdAt ?? 0);

  /// 重新配对后换用新的地址和名称，立即重连。
  void repaired(PairedHost next) {
    host = next;
    client.reconnect();
  }

  /// 会话页的状态。离开页面后仍保留，没发出去的内容不会丢。
  Conversation conversation(String sessionId) => _conversations[sessionId] ??= Conversation(client, sessionId);

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  void _onStatus(ConnectionStatus next, Device? device) {
    status = next;
    if (device != null && device.name != host.name) {
      host = host.renamed(device.name);
      onRenamed();
    }
    if (next == ConnectionStatus.open) {
      _projects.run();
      _sessions.run();
      for (final conversation in _conversations.values) {
        conversation.confirm();
      }
    }
    notifyListeners();
  }

  void _onRefreshed(String? failure) {
    error = failure;
    notifyListeners();
  }

  /// 协议的列表里没有运行状态，逐个订阅会话得出。
  void _follow(Set<String> ids) {
    for (final id in _following.keys.toSet().difference(ids)) {
      _following.remove(id)!();
      _activities.remove(id);
    }
    for (final id in ids.difference(_following.keys.toSet())) {
      SessionActivity activity() => _activities[id] ??= SessionActivity();
      _following[id] = client.subscribe(
        id,
        onSnapshot: (snapshot) {
          activity().restore(snapshot);
          notifyListeners();
        },
        onEvent: (event) {
          // 流式输出不影响列表。
          if (event is ItemDelta) return;
          activity().apply(event);
          notifyListeners();
        },
      );
    }
  }
}

/// 同一个列表一次只读一份，读取期间又有变化时读完再读一次。
class _Refresh {
  _Refresh(this._load, this._done);

  final Future<void> Function() _load;
  final void Function(String? error) _done;
  bool _running = false;
  bool _again = false;

  Future<void> run() async {
    _again = true;
    if (_running) return;
    _running = true;
    try {
      while (_again) {
        _again = false;
        await _load();
      }
      _done(null);
    } on Disconnected {
      // 重连后会重新读取。
    } on Exception catch (error) {
      _done('$error');
    } finally {
      _running = false;
    }
  }
}
