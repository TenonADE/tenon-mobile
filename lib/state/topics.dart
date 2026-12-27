import 'package:tenon_protocol/tenon_protocol.dart';

/// [mode] 比主对话的 [limit] 放得更开。为 null 是 Agent 自己的默认，不知道是哪一档，按最开的比。
bool _higher(PermissionMode? limit, PermissionMode? mode) => limit == null
    ? mode != null && mode != PermissionMode.approvalRequired
    : (mode ?? PermissionMode.fullAccess).index > limit.index;

/// Domo 提议的话题换到 [runtime] 上的配置，权限不高于主对话。没有合适的档位时返回 null，规则和桌面端一致。
SessionConfig? topicConfig(Runtime runtime, PermissionMode? limit) {
  final RuntimeCapabilities(:permissionModes, :defaultPermissionMode) = runtime.capabilities;
  final allowed = permissionModes.where((mode) => !_higher(limit, mode));
  if (allowed.isNotEmpty) {
    return SessionConfig(permissionMode: allowed.reduce((a, b) => a.index > b.index ? a : b));
  }
  return _higher(limit, defaultPermissionMode) ? null : const SessionConfig();
}
