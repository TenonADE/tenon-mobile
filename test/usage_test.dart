import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/usage.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

/// 计算规则和桌面端 `usage.test.ts` 的用例一致。
void main() {
  group('用量合计', () {
    test('命中率按输入算，写入缓存的算进输入', () {
      final total = sumUsage([
        usageRecord(input: 10, write: 90, read: 300, output: 5),
        usageRecord(input: 100, read: 500, output: 7, calls: 3),
      ])!;
      expect((total.input, total.cached, total.output, total.hitRate), (1000, 800, 12, 0.8));
      expect((total.speed, total.partialOutput), (null, false));
    });

    test('没有报告的数据不当作 0', () {
      final bare = sumUsage([usageRecord(input: 10)])!;
      expect((bare.input, bare.cached, bare.output, bare.hitRate, bare.partialOutput), (10, null, null, null, true));
      // 没有报告缓存的请求不拉低命中率。
      final mixed = sumUsage([usageRecord(input: 100, read: 100), usageRecord(input: 800)])!;
      expect((mixed.input, mixed.cached, mixed.hitRate), (1000, 100, 0.5));
      final missed = sumUsage([usageRecord(input: 100, read: 0), usageRecord(input: 800)])!;
      expect((missed.input, missed.cached, missed.hitRate), (900, 0, 0));
    });
  });

  group('输出速度', () {
    UsageRecord fast({int? output = 60, int? took = 1500, int? first = 500}) =>
        usageRecord(output: output, took: took, first: first);
    final slow = usageRecord(output: 60, took: 3000, first: 0);
    UsageRecord child(int took) => usageRecord(output: 900, took: took, first: 400, subagent: true);

    test('扣掉等首字的时间后，生成满半秒才计算速度', () {
      expect(fast().request.speed, 60);
      expect(slow.request.speed, 20);
      expect(child(900).request.speed, 1800);
      expect(child(899).request.speed, isNull);
    });

    test('缺少任一计时或没有输出时不计算速度，也不参与合计', () {
      for (final invalid in [
        fast(took: null),
        fast(first: null),
        fast(output: null),
        fast(output: 0),
        fast(took: 501),
      ]) {
        expect(invalid.request.speed, isNull);
        expect(sumUsage([invalid, slow])!.speed, 20);
      }
    });

    test('按主线生成时间加权，子 Agent 只计入用量', () {
      final total = sumUsage([fast(), slow, child(900)])!;
      expect((total.output, total.speed), (1020, 30));
      expect(sumUsage([child(900)])!.speed, isNull);
    });
  });

  test('数字的写法和桌面端一致', () {
    expect([980, 1234, 50000, 123456, 1000000].map(compactTokens), ['980', '1.2K', '50K', '123.5K', '1M']);
    expect([3.14, 9.96, 42.4].map(formatSpeed), ['3.1', '10.0', '42']);
    expect([0.0421, 1.456].map(formatCost), [r'$0.042', r'$1.46']);
  });

  test('旧端不支持汇总时每次只读一页，不能当作完整用量', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    useRealNetwork();
    final desk = await FakeDesk.start();
    desk
      ..sessions = [session('s')]
      ..requests = [for (var at = 1200; at > 0; at--) usageRecord(at: at, input: 1)];
    final computers = await pairAll([desk]);
    final history = computers.all.single.usageOf('s');
    int pages() => desk.commands.whereType<ListUsageRequests>().length;
    await history.load();
    expect((history.records.length, pages()), (0, 1));
    expect(history.incomplete, isTrue);
    expect(desk.commands.whereType<ListUsageRequests>().single.overview, isTrue);

    desk.requests = [usageRecord(at: 1202, input: 1), usageRecord(at: 1201, input: 1), ...desk.requests];
    await history.load();
    expect(pages(), 2);
    expect(history.overview, isNull);

    desk.usageOverview = const SessionUsageOverview(
      total: UsageMetrics(requests: 1202, input: 1600, fresh: 120, partialOutput: false),
      limited: false,
    );
    desk.requests = [for (var at = 15; at > 0; at--) usageRecord(at: at, input: 1, output: 50, first: 350, took: 1500)];
    await history.load();
    expect(history.records.length, 12);
    expect(history.overview?.total?.requests, 1202);
    expect(pages(), 3);
    expect(history.incomplete, isFalse);
  });
}
