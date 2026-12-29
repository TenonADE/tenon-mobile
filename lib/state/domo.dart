import 'dart:convert';

import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'computer.dart';
import 'computers.dart';

/// 每次只改一个项目。保存时把同一项修改应用到电脑刚返回的绑定上。
typedef ProjectChange = SessionPlugin Function(SessionPlugin);

SessionPlugin managed(SessionPlugin binding, String? own) {
  final ids = binding.projectIds?.where((id) => id != own).toList() ?? [];
  return SessionPlugin(
    pluginId: binding.pluginId,
    projectIds: ids.isEmpty ? null : ids,
    remoteProjects: binding.remoteProjects,
  );
}

/// 新建 Domo。断线后原样再试沿用同一个请求 ID，由电脑核对是否已经建好。
class DomoCreation {
  String? _requestId;
  (Computer, String)? _requested;

  /// 建好后头像或长期要求没存成也算建好，原因放在 `unsaved`，长期要求留作草稿。电脑已移除时返回 null。
  Future<({Session session, Exception? unsaved})?> create(
    Computers computers,
    Computer computer,
    CreateSession command, {
    AvatarUpdate? avatar,
    String? role,
  }) async {
    final key = (computer, jsonEncode(command));
    if (_requested != key) _requestId = null;
    _requested = key;
    final Session session;
    try {
      session = await computer.client.request<Session>(command, requestId: _requestId ??= newRequestId());
    } on Exception catch (error) {
      if (error is! Disconnected) _requestId = null;
      rethrow;
    }
    if (!computers.all.contains(computer)) return null;
    computer.putSession(session);
    if (avatar == null && role == null) return (session: session, unsaved: null);
    try {
      final updated = await computer.client.request<Session>(
        SetSuperAgentSettings(
          sessionId: session.id,
          avatar: avatar == null ? null : Nullable(avatar),
          roleInstructions: role == null ? null : Nullable(role),
        ),
      );
      if (computers.all.contains(computer)) computer.putSession(updated);
      return (session: updated, unsaved: null);
    } on Exception catch (error) {
      if (role != null) computers.setRoleDraft(computer, session.id, role);
      return (session: session, unsaved: error);
    }
  }
}

Future<Session> _latest(DaemonClient client, String id) async {
  final result = await client.request<ListSessionsResult>(const ListSessions());
  return result.sessions.firstWhere((session) => session.id == id);
}

/// 长期要求是整段覆盖的。先重读，和开始编辑时的 [base] 不同就不写，返回别处存下的版本。
Future<({Session session, bool conflict})> saveRole(
  DaemonClient client,
  String id,
  String? role, {
  required String? base,
}) async {
  final latest = await _latest(client, id);
  final saved = latest.superAgentSettings?.roleInstructions;
  if (saved != base && saved != role) return (session: latest, conflict: true);
  final updated = await client.request<Session>(SetSuperAgentSettings(sessionId: id, roleInstructions: Nullable(role)));
  return (session: updated, conflict: false);
}

/// 绑定要整份提交。先重读，[change] 在电脑最新的绑定上改。
Future<Session> saveBindings(
  DaemonClient client,
  String id,
  List<SessionPlugin> Function(Session latest) change,
) async => client.request<Session>(SetSessionPlugins(sessionId: id, plugins: change(await _latest(client, id))));

/// 只改点选的项目或插件，并保留其他端的更改。
List<SessionPlugin> changeBindings(
  Session latest,
  SessionPlugin coordinator, {
  ProjectChange? project,
  String? plugin,
  bool on = false,
}) => [
  for (final p in latest.plugins!)
    if (p == coordinator && project != null) project(managed(p, latest.projectId)) else if (p.pluginId != plugin) p,
  if (plugin != null && on) SessionPlugin(pluginId: plugin),
];
