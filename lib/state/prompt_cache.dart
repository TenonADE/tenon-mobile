import 'package:tenon_protocol/tenon_protocol.dart';

/// Agent 没报告缓存时长时按模型估算，和桌面侧栏用同一套数值。没有服务商信息的模型不猜。
Duration? _retention(String harness, String model) {
  const short = Duration(minutes: 5);
  const hour = Duration(hours: 1);
  switch (harness) {
    case 'pi':
      final [provider, ...rest] = model.split('/');
      final name = rest.firstOrNull ?? '';
      if (name.isEmpty) return null;
      if (provider == 'anthropic') return short;
      if (provider == 'openai' || provider == 'openai-codex') return _retention('codex', name);
      return provider.startsWith('google') && name.startsWith('gemini-') ? hour : null;
    case 'claude':
      return short;
    case 'agy':
      if (model.startsWith('claude-')) return short;
      return model.startsWith('gemini-') ? hour : null;
    case 'codex':
      final version = RegExp(r'^gpt-(\d+)(?:\.(\d+))?').firstMatch(model);
      if (version == null) return null;
      final major = int.parse(version[1]!);
      return major > 5 || major == 5 && int.parse(version[2] ?? '0') >= 5 ? const Duration(minutes: 30) : short;
    default:
      return null;
  }
}

/// 提示词缓存在 [now] 是否已到期，没有请求记录也算。不知道期限时为 false。
///
/// [known] 表示电脑会报告缓存时间，这时没有时间才说明没有记录。
bool promptCacheExpired(
  Session session,
  ActivitySummary? activity, {
  required bool known,
  required String? harness,
  required String? defaultModelId,
  required DateTime now,
}) {
  // 原生分叉在自己开始对话前沿用截点的时间，回放与新话题没有这份记录。
  final inherited = activity?.status == null ? session.forkedFrom?.cache : null;
  final (last, reported) = activity?.lastRequestAt != null
      ? (activity!.lastRequestAt, activity.cacheTtlSeconds)
      : (inherited?.lastRequestAt, inherited?.cacheTtlSeconds);
  if (last == null) return known && activity != null;
  final model = session.config.modelId ?? activity?.requestModel ?? defaultModelId ?? '';
  final ttl = reported != null ? Duration(seconds: reported) : _retention(harness ?? '', model.toLowerCase());
  return ttl != null && last + ttl.inMilliseconds <= now.millisecondsSinceEpoch;
}
