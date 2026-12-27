import 'package:intl/intl.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import 'choose.dart';

/// 省略探测状态时按可用处理。
RuntimeDiscoveryStatus discoveryOf(Runtime runtime) => runtime.discoveryStatus ?? RuntimeDiscoveryStatus.ready;

/// Agent 列表排序：可用 → 探测中/未登录/失败 → 未安装（保持同档内原有顺序）。
List<Runtime> sortRuntimes(List<Runtime> runtimes) {
  int tier(Runtime runtime) => switch (discoveryOf(runtime)) {
    RuntimeDiscoveryStatus.ready => 0,
    RuntimeDiscoveryStatus.discovering || RuntimeDiscoveryStatus.notLoggedIn || RuntimeDiscoveryStatus.failed => 1,
    RuntimeDiscoveryStatus.notInstalled => 2,
  };
  return [
    for (final t in const [0, 1, 2]) ...runtimes.where((item) => tier(item) == t),
  ];
}

/// Agent 易读名称：首字母大写，同 harness 多账号或非 `default` 账号时拼 `· accountId`。
String runtimeDisplayName(Runtime runtime, Iterable<Runtime> all) {
  final base = runtime.harness.isEmpty ? runtime.harness : capitalize(runtime.harness);
  final multiple = all.where((item) => item.harness == runtime.harness).length > 1;
  if (multiple || (runtime.accountId.isNotEmpty && runtime.accountId != 'default')) {
    return '$base · ${runtime.accountId}';
  }
  return base;
}

/// 列表行右侧展示的最紧迫额度窗口：优先取 `usedRatio` 最大者，否则取第一个有 `remaining` 的窗口。
QuotaWindow? mostUrgentQuotaWindow(List<QuotaWindow> windows) {
  if (windows.isEmpty) return null;
  QuotaWindow? maxUsed;
  for (final window in windows) {
    if (window.usedRatio case final ratio?) {
      if (maxUsed == null || ratio > maxUsed.usedRatio!) maxUsed = window;
    }
  }
  if (maxUsed != null) return maxUsed;
  return windows.where((window) => window.remaining != null).firstOrNull ?? windows.first;
}

/// Agent 是否支持额度（被动上报或主动刷新任一即可）。
bool supportsRuntimeQuota(Runtime runtime) =>
    (runtime.capabilities.quotaReport ?? false) || (runtime.capabilities.refreshQuota ?? false);

/// 剩余量文字：整数不带小数位，带可选单位。
String formatQuotaAmount(num amount, String? unit) {
  final number = amount is int || amount == amount.truncateToDouble() ? '${amount.toInt()}' : '$amount';
  final suffix = unit?.trim();
  return suffix == null || suffix.isEmpty ? number : '$number $suffix';
}

/// 额度重置或更新时间：当天只显示时刻，跨天带日期。
String formatQuotaTime(Strings strings, int timestampMs, {DateTime? now}) {
  final at = DateTime.fromMillisecondsSinceEpoch(timestampMs);
  final current = now ?? DateTime.now();
  final time = DateFormat('HH:mm').format(at);
  final sameDay = at.year == current.year && at.month == current.month && at.day == current.day;
  if (sameDay) return time;
  final day = DateFormat.MMMd(strings.localeName).format(at);
  return '$day $time';
}

String discoveryLabel(Strings strings, RuntimeDiscoveryStatus status) => switch (status) {
  RuntimeDiscoveryStatus.discovering => strings.discoveryDiscovering,
  RuntimeDiscoveryStatus.ready => strings.discoveryReady,
  RuntimeDiscoveryStatus.notInstalled => strings.discoveryNotInstalled,
  RuntimeDiscoveryStatus.notLoggedIn => strings.discoveryNotLoggedIn,
  RuntimeDiscoveryStatus.failed => strings.discoveryFailed,
};
