import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/usage.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

/// 计算规则和桌面端 `usage.test.ts` 的用例一致。
void main() {
  group('用量合计', () {
    test('命中率按输入算，写入缓存的算进输入', () {
      final total = UsageTotal([
        usageRecord(input: 10, write: 90, read: 300, output: 5),
        usageRecord(input: 100, read: 500, output: 7, calls: 3),
      ]);
      expect((total.input, total.cached, total.output, total.hitRate), (1000, 800, 12, 0.8));
      expect((total.speed, total.partialOutput), (null, false));
    });

    test('没有报告的数据不当作 0', () {
      final bare = UsageTotal([usageRecord(input: 10)]);
      expect((bare.input, bare.cached, bare.output, bare.hitRate, bare.partialOutput), (10, null, null, null, true));
      // 没有报告缓存的请求不拉低命中率。
      final mixed = UsageTotal([usageRecord(input: 100, read: 100), usageRecord(input: 800)]);
      expect((mixed.input, mixed.cached, mixed.hitRate), (1000, 100, 0.5));
      final missed = UsageTotal([usageRecord(input: 100, read: 0), usageRecord(input: 800)]);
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
        expect(UsageTotal([invalid, slow]).speed, 20);
      }
    });

    test('按主线生成时间加权，子 Agent 只计入用量', () {
      final total = UsageTotal([fast(), slow, child(900)]);
      expect((total.output, total.speed), (1020, 30));
      expect(UsageTotal([child(900)]).speed, isNull);
    });
  });

  test('数字的写法和桌面端一致', () {
    expect([980, 1234, 50000, 123456, 1000000].map(compactTokens), ['980', '1.2K', '50K', '123.5K', '1M']);
    expect([3.14, 9.96, 42.4].map(formatSpeed), ['3.1', '10.0', '42']);
    expect([0.0421, 1.456].map(formatCost), [r'$0.042', r'$1.46']);
  });

  testWidgets('先读全部，之后只读到已有的最新一条', (tester) async {
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..sessions = [session('s')]
      ..requests = [for (var at = 1200; at > 0; at--) usageRecord(at: at, input: 1)];
    final all = await tester.pairWith([desk]);
    addTearDown(() async {
      all.dispose();
      await tester.runAsync(desk.host.close);
    });
    final computer = all.all.single;
    await tester.waitFor(() => computer.sessions != null);
    final history = computer.usageOf('s');
    int pages() => desk.commands.whereType<ListUsageRequests>().length;
    await tester.runAsync(history.load);
    expect(history.records.length, 1200);
    expect(pages(), 3);

    desk.requests = [usageRecord(at: 1202, input: 1), usageRecord(at: 1201, input: 1), ...desk.requests];
    await tester.runAsync(history.load);
    expect(pages(), 4);
    expect([for (final record in history.records.take(3)) record.request.at], [1202, 1201, 1200]);
    expect(history.records.length, 1202);
  });
}
