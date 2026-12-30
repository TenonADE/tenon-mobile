import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';

/// 电脑为每个对话最多保留这么多次请求。
const keptRequests = 2000;

final _compact = NumberFormat.compact(locale: 'en')
  ..significantDigitsInUse = false
  ..maximumFractionDigits = 1;

String compactTokens(int tokens) => _compact.format(tokens);

String formatPercent(num ratio) => '${(ratio * 100).round()}%';

String formatSpeed(num speed) => speed < 10 ? speed.toStringAsFixed(1) : '${speed.round()}';

String formatCost(num usd) => '\$${usd.toStringAsFixed(usd < 1 ? 3 : 2)}';

extension RequestUsage on UsageRequest {
  /// 新输入，包括写入缓存的部分。
  int get freshInput => inputTokens + (cacheWriteTokens ?? 0);

  /// 全部输入，含缓存命中。
  int get totalInput => freshInput + (cacheReadTokens ?? 0);

  int? get waitMs =>
      calls != null || firstTokenMs == null || durationMs != null && firstTokenMs! >= durationMs! ? null : firstTokenMs;

  /// 生成用了多少毫秒，算不出速度时为 0。
  int get _generationMs {
    if (durationMs == null || waitMs == null || (outputTokens ?? 0) == 0) return 0;
    // 短回复可能在几毫秒内一起送达，速度失真。
    final ms = durationMs! - firstTokenMs!;
    return ms >= 500 ? ms : 0;
  }

  /// 每秒输出的 token。
  double? get speed => _perSecond(outputTokens ?? 0, _generationMs);
}

double? _perSecond(int tokens, int ms) => ms == 0 ? null : tokens / (ms / 1000);

/// 旧版电脑只返回原始用量页。仅在一页能覆盖整个对话时本地合计。
UsageMetrics? sumUsage(Iterable<UsageRecord> records) {
  if (records.isEmpty) return null;
  var input = 0, measured = 0, calls = 0, children = 0;
  int? cached, output;
  var partial = false;
  var timed = 0, timedOutput = 0, timedMs = 0;
  final waits = <int>[];
  for (final record in records) {
    final request = record.request;
    calls += request.calls ?? 1;
    input += request.totalInput;
    if (request.cacheReadTokens case final read?) {
      cached = (cached ?? 0) + read;
      measured += request.totalInput;
    }
    if (request.outputTokens case final tokens?) {
      output = (output ?? 0) + tokens;
    } else {
      partial = true;
    }
    if (request.subagent == true || record.childSessionId != null) {
      children += request.calls ?? 1;
      continue;
    }
    if (request.waitMs case final wait?) waits.add(wait);
    if (request._generationMs > 0) {
      timed++;
      timedOutput += request.outputTokens!;
      timedMs += request._generationMs;
    }
  }
  waits.sort();
  final mid = waits.length ~/ 2;
  return UsageMetrics(
    input: input,
    fresh: input - (cached ?? 0),
    requests: calls,
    cached: cached,
    output: output,
    hitRate: measured == 0 ? null : cached! / measured,
    speed: _perSecond(timedOutput, timedMs),
    firstTokenMs: waits.isEmpty ? null : (waits[mid] + waits[(waits.length - 1) ~/ 2]) / 2,
    subagentRequests: children,
    waitRequests: waits.isEmpty ? null : waits.length,
    timedRequests: timed == 0 ? null : timed,
    partialOutput: partial,
  );
}

/// 是同一次请求。重新读取后对象会换，按内容认。
bool sameRecord(UsageRecord a, UsageRecord b) =>
    identical(a, b) || a.request.at == b.request.at && jsonEncode(a.toJson()) == jsonEncode(b.toJson());

/// 一个对话的模型请求，以电脑保存的为准。
class UsageHistory extends ChangeNotifier {
  UsageHistory(this._client, this.sessionId);

  final DaemonClient _client;
  final String sessionId;

  /// 从新到旧。
  List<UsageRecord> records = const [];
  SessionUsageOverview? overview;
  bool incomplete = false;

  bool _loading = false;
  bool _again = false;

  /// 读取新的请求。读取期间又有变化时，读完再读一次。
  Future<void> load() async {
    _again = true;
    if (_loading) return;
    _loading = true;
    try {
      while (_again) {
        _again = false;
        // 旧端忽略 overview 时也只取一页，避免为一个弹框下载整个会话。
        final page = await _client.request<UsageRequestPage>(
          ListUsageRequests(sessionId: sessionId, overview: true, limit: 12),
        );
        incomplete = page.overview == null && page.nextCursor != null;
        final turnId = page.requests.where((r) => r.request.subagent != true).firstOrNull?.turnId;
        overview =
            page.overview ??
            (incomplete
                ? null
                : SessionUsageOverview(
                    limited: false,
                    total: sumUsage(page.requests),
                    turnId: turnId,
                    turn: turnId == null
                        ? null
                        : sumUsage(page.requests.where((r) => (r.parentTurnId ?? r.turnId) == turnId)),
                  ));
        records = page.requests
            .where((r) => r.childSessionId == null && r.request.subagent != true && r.request.waitMs != null)
            .take(12)
            .toList();
        notifyListeners();
      }
    } on Disconnected {
      // 重连后会再读。
    } on Exception catch (error) {
      debugPrint('读取用量失败 $sessionId: $error');
    } finally {
      _loading = false;
    }
  }
}
