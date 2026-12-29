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

String formatSpeed(double speed) => speed < 10 ? speed.toStringAsFixed(1) : '${speed.round()}';

String formatCost(num usd) => '\$${usd.toStringAsFixed(usd < 1 ? 3 : 2)}';

extension RequestUsage on UsageRequest {
  /// 新输入，包括写入缓存的部分。
  int get freshInput => inputTokens + (cacheWriteTokens ?? 0);

  /// 全部输入，含缓存命中。
  int get totalInput => freshInput + (cacheReadTokens ?? 0);

  /// 生成用了多少毫秒，算不出速度时为 0。
  int get _generationMs {
    if (durationMs == null || firstTokenMs == null || (outputTokens ?? 0) == 0) return 0;
    // 短回复可能在几毫秒内一起送达，速度失真。
    final ms = durationMs! - firstTokenMs!;
    return ms >= 500 ? ms : 0;
  }

  /// 每秒输出的 token。
  double? get speed => _perSecond(outputTokens ?? 0, _generationMs);
}

double? _perSecond(int tokens, int ms) => ms == 0 ? null : tokens / (ms / 1000);

/// 几次请求的合计。Agent 没有报告缓存或输出时为 null，不当作 0。
class UsageTotal {
  UsageTotal(Iterable<UsageRecord> records) {
    // 命中率只看报告了缓存的请求。
    var measured = 0;
    var (timedOutput, timedMs) = (0, 0);
    for (final UsageRecord(:request) in records) {
      input += request.totalInput;
      if (request.cacheReadTokens case final read?) {
        cached = (cached ?? 0) + read;
        measured += request.totalInput;
      }
      final tokens = request.outputTokens;
      if (tokens == null) {
        partialOutput = true;
        continue;
      }
      output = (output ?? 0) + tokens;
      final ms = request._generationMs;
      if (ms > 0 && request.subagent != true) {
        timedOutput += tokens;
        timedMs += ms;
      }
    }
    if (measured > 0) hitRate = cached! / measured;
    speed = _perSecond(timedOutput, timedMs);
  }

  /// 全部已知输入，含缓存命中。
  int input = 0;
  int? cached;
  int? output;
  double? hitRate;

  /// 主线请求每秒输出的 token。
  double? speed;

  /// 有些请求没有报告输出，[output] 比实际少。
  bool partialOutput = false;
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
        records = await _read();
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

  /// 从最新一页往回读，遇到已有的最新一条就接上。电脑已删掉更早的，接上的也去掉。
  Future<List<UsageRecord>> _read() async {
    final newest = records.firstOrNull;
    final fresh = <UsageRecord>[];
    String? cursor;
    do {
      final page = await _client.request<UsageRequestPage>(
        ListUsageRequests(sessionId: sessionId, limit: newest == null ? 500 : 50, cursor: cursor),
      );
      final at = newest == null ? -1 : page.requests.indexWhere((record) => sameRecord(record, newest));
      if (at >= 0) {
        fresh.addAll(page.requests.take(at).followedBy(records));
        break;
      }
      fresh.addAll(page.requests);
      cursor = page.nextCursor;
    } while (cursor != null);
    return fresh.take(keptRequests).toList();
  }
}
