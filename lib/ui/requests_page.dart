import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../state/computer.dart';
import 'app_shell.dart';
import 'session_panel_page.dart';

void openRequests(BuildContext context, Computer computer, Session session, UsageRecord? record) {
  final target = record == null
      ? null
      : PluginRequestLink(sessionId: session.id, runId: record.runId, at: record.request.at);
  Navigator.pop(context);
  AppShell.open(
    context,
    SessionPanelPage(
      computer: computer,
      session: session,
      pluginId: 'requests',
      title: (s) => s.requestsTitle,
      target: target,
      closeOnBack: target != null,
      accepts: (payload) => requestAllowed(payload, target),
    ),
  );
}

/// 仅接受 requests/src/messages.ts 中的只读操作。定位只允许打开页面时选中的那次。
bool requestAllowed(Map<String, Object?> payload, PluginRequestLink? target) {
  final length = payload.length;
  if (payload case {'type': 'list', 'limit': int limit}) return length == 2 && limit > 0;
  if (payload['id'] is! int) return false;
  if (payload case {'type': 'locate', 'target': final Map link}) {
    return length == 3 &&
        target != null &&
        link.length == 4 &&
        link['type'] == 'request' &&
        link['sessionId'] == target.sessionId &&
        link['runId'] == target.runId &&
        link['at'] == target.at;
  }
  bool index(String key) => switch (payload[key]) {
    int n => n >= 0,
    _ => false,
  };
  if (payload['type'] == 'lines' || payload['type'] == 'line') {
    return index('source') &&
        index('file') &&
        index('from') &&
        (payload['type'] == 'lines' ? length == 5 : length == 6 && index('line'));
  }
  if (payload['key'] is! String) return false;
  return switch (payload['type']) {
    'detail' => length == 3,
    'search' => length == 4 && payload['query'] is String,
    'items' || 'text' =>
      const {'params', 'system', 'tools', 'history', 'output', 'raw'}.contains(payload['section']) &&
          index('from') &&
          (payload['type'] == 'items' ? length == 5 : length == 6 && index('index')),
    _ => false,
  };
}
