import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/prompt_cache.dart';
import 'package:tenon_mobile/state/tasks.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';

const _last = 1000000;
DateTime _after(Duration time) => DateTime.fromMillisecondsSinceEpoch(_last + time.inMilliseconds);

ActivitySummary _done(String id, {int? last = _last, int? ttl, int waiting = 0, ExecutionStatus? status}) =>
    ActivitySummary(
      sessionId: id,
      waitingCount: waiting,
      status: status ?? ExecutionStatus.completed,
      lastRequestAt: last,
      cacheTtlSeconds: ttl,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  bool expired(
    ActivitySummary? activity,
    Duration passed, {
    Session? chat,
    bool known = true,
    String harness = 'claude',
    String? model,
  }) => promptCacheExpired(
    chat ?? session('s'),
    activity,
    known: known,
    harness: harness,
    defaultModelId: model,
    now: _after(passed),
  );

  test('按报告的时长到期；没有记录算到期，电脑不报告时算未知', () {
    expect(expired(_done('s', ttl: 3600), const Duration(minutes: 31)), isFalse);
    expect(expired(_done('s', ttl: 3600), const Duration(hours: 1)), isTrue);
    expect(expired(_done('s', ttl: 300), const Duration(minutes: 31)), isTrue);
    expect(expired(_done('s', last: null), Duration.zero), isTrue);
    expect(expired(_done('s', last: null), Duration.zero, known: false), isFalse);
    expect(expired(null, Duration.zero), isFalse);
  });

  for (final (harness, model, minutes) in [
    ('codex', 'gpt-5.4', 5),
    ('codex', 'gpt-5.5', 30),
    ('codex', 'gpt-6', 30),
    ('claude', 'opus', 5),
    ('agy', 'gemini-3', 60),
    ('pi', 'openai-codex/gpt-6', 30),
  ]) {
    test('$harness $model 缺时长时按 $minutes 分钟估算', () {
      final limit = Duration(minutes: minutes);
      expect(expired(_done('s'), limit - const Duration(seconds: 1), harness: harness, model: model), isFalse);
      expect(expired(_done('s'), limit, harness: harness, model: model), isTrue);
    });
  }

  test('认不出的模型期限未知，不算到期', () {
    for (final (harness, model) in [('grok', 'grok-5'), ('codex', null), ('pi', 'gpt-6')]) {
      expect(expired(_done('s'), const Duration(days: 9), harness: harness, model: model), isFalse);
    }
  });

  test('原生分叉只在首轮前沿用截点的时间', () {
    final fork = session(
      's',
      more: {
        'forkedFrom': {
          'sessionId': 'p',
          'at': {'kind': 'turn', 'id': 't'},
          'method': 'native',
          'throughSeq': 5,
          'replayedTokens': 0,
          'cache': {'lastRequestAt': _last, 'cacheTtlSeconds': 300},
        },
      },
    );
    const fresh = ActivitySummary(sessionId: 's', waitingCount: 0);
    expect(expired(fresh, const Duration(minutes: 4), chat: fork), isFalse);
    expect(expired(fresh, const Duration(minutes: 5), chat: fork), isTrue);
    expect(expired(_done('s', last: null), const Duration(minutes: 4), chat: fork), isTrue);
  });

  group('列表', () {
    late FakeDesk desk;
    late Computers computers;
    setUp(() async {
      useRealNetwork();
      desk = await FakeDesk.start();
      computers = await Computers.load();
    });
    tearDown(() async {
      computers.dispose();
      await desk.host.close();
    });

    Future<Map<String, bool>> dims() async {
      await computers.pair(desk.host.link());
      await until(() => computers.all.single.sessions != null);
      final tasks = Tasks(computers.all, now: _after(const Duration(minutes: 31)));
      return {for (final task in tasks.all) task.session.id: task.dimAgent};
    }

    test('空闲的对话缓存没过期时亮着，正在回复和等用户处理的一直亮', () async {
      desk
        ..sessions = [
          for (final id in ['hour', 'short', 'none', 'running', 'waiting']) session(id),
        ]
        ..activities = [
          _done('hour', ttl: 3600),
          _done('short', ttl: 300),
          _done('none', last: null),
          _done('running', ttl: 300, status: ExecutionStatus.running),
          _done('waiting', ttl: 300, waiting: 1),
        ];
      expect(await dims(), {'hour': false, 'short': true, 'none': true, 'running': false, 'waiting': false});
    });

    test('旧版电脑不报告缓存时间，保持亮色', () async {
      desk
        ..reportsCache = false
        ..sessions = [session('s')]
        ..activities = [_done('s', last: null)];
      expect(await dims(), {'s': false});
    });
  });
}
