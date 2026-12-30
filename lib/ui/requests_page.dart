import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../state/computer.dart';
import 'app_shell.dart';
import 'session_panel_page.dart';

void openRequests(BuildContext context, Computer computer, Session session) {
  Navigator.pop(context);
  AppShell.open(
    context,
    SessionPanelPage(
      computer: computer,
      session: session,
      pluginId: 'requests',
      title: (s) => s.requestsTitle,
      accepts: requestAllowed,
    ),
  );
}

/// 手机只订阅轮次摘要；点开某轮后才取动作和数字。没有读取正文、历史或原始记录的通道。
bool requestAllowed(Map<String, Object?> payload) {
  if (payload case {'type': 'list', 'limit': int limit}) return payload.length == 2 && limit > 0 && limit <= 2000;
  if (payload case {'type': 'expand', 'key': String key, 'open': bool _}) {
    return payload.length == 3 && key.isNotEmpty && key.length <= 1024;
  }
  return false;
}
