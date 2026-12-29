import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/l10n/strings.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/avatar_set.dart';
import 'package:tenon_mobile/ui/domo_avatar.dart';
import 'package:tenon_mobile/ui/harness_mark.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_mobile/ui/tall_row.dart';
import 'package:tenon_mobile/ui/task_row.dart';
import 'package:tenon_mobile/ui/theme.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';
import 'line_icons.dart';

void main() {
  Future<FakeDesk> start(WidgetTester tester, {String name = '书房的 Mac'}) async => (await tester.runAsync(() {
    useRealNetwork();
    return FakeDesk.start(name: name);
  }))!;

  /// 启动 App，测试结束时关闭。
  Future<Computers> launch(WidgetTester tester, List<FakeDesk> desks) async {
    tester.usePhone();
    final computers = await tester.pairWith(desks);
    await tester.pumpWidget(TenonApp(computers));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      computers.dispose();
      for (final desk in desks) {
        await tester.runAsync(desk.host.close);
      }
    });
    await tester.waitFor(() => computers.all.every((computer) => computer.sessions != null));
    await tester.pump();
    return computers;
  }

  List<Map<String, Object?>> updates(FakeDesk desk) => [
    for (final command in desk.commands)
      if (command is UpdateSession || command is UpdateGroup || command is UpdateProject || command is RemoveProject)
        command.toJson()..remove('type'),
  ];

  Future<void> hold(WidgetTester tester, String title) async {
    await tester.show(find.text(title));
    await tester.longPress(find.text(title));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> swipe(WidgetTester tester, String title) async {
    await tester.show(find.text(title));
    await tester.drag(find.text(title), const Offset(-160, 0));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  /// 点滑开的那一行，标题已经移出屏幕，点它还露着的部分。
  Future<void> tapOpened(WidgetTester tester, String title) =>
      tester.tapAt(Offset(120, tester.getCenter(find.text(title)).dy));

  Project project(String id, {String? group, String name = '工作'}) => Project(
    id: id,
    deviceId: 'host',
    name: id,
    path: '/$id',
    group: group == null ? null : SavedGroup(id: group, name: name, updatedAt: 1),
  );
  Map<String, Object?> chats(String id, String name) => {
    'group': {'id': id, 'name': name, 'updatedAt': 1},
  };

  /// 从上到下第一次出现的位置。
  double top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text).first).dy;

  final sheet = find.byType(BottomSheet);
  Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));

  testWidgets('按项目显示，并随推送和列表变化更新，断线时标出离线', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [
        session('a', title: '整理下载文件夹'),
        session('b', title: '写周报', projectId: 'tmp'),
        session('c', title: '内部步骤', parent: 'a'),
      ]
      ..activities = [activity('a', status: ExecutionStatus.running)];
    await launch(tester, [desk]);

    await tester.show(mark('进行中'));
    // 只有一台也显示电脑名。
    for (final text in ['书房的 Mac', '直连', 'tenon', '无项目', '整理下载文件夹', '写周报']) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.text('项目'), findsNothing);
    expect(find.text('内部步骤'), findsNothing);
    expect(find.bySemanticsLabel('“整理下载文件夹”的子对话'), findsNothing);

    desk.push(activity('a', status: ExecutionStatus.failed));
    await tester.show(mark('出错了'));
    expect(find.text('1 件需要你'), findsOneWidget);

    desk.changeSessions([session('a', title: '整理下载文件夹', pinned: true), session('d', title: '新任务')]);
    await tester.show(find.text('新任务'));
    expect(findLine(LineIcons.pushPin), findsOneWidget);
    expect(find.text('写周报'), findsNothing);

    await tester.runAsync(() async {
      await desk.host.close();
      await desk.host.sockets.last.close();
    });
    await tester.waitOffline();
    expect(find.text('离线'), findsOneWidget);
    expect(find.textContaining('下面是上次同步的状态。'), findsNothing);
    // 离线时不能改，不弹菜单。
    await hold(tester, '新任务');
    expect(sheet, findsNothing);
  });

  testWidgets('收起的电脑和项目重启后仍收起，标出里面最要紧的状态', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [session('a', title: '写周报')]
      ..activities = [activity('a', waiting: 1)];
    final computers = await launch(tester, [desk]);
    await tester.tapOn(find.text('tenon'));
    expect(find.text('写周报'), findsNothing);
    expect(mark('等你处理'), findsOneWidget);
    await tester.tapOn(find.text('书房的 Mac'));
    expect(find.text('tenon'), findsNothing);
    expect(mark('等你处理'), findsOneWidget);
    final folded = await tester.runAsync(() => const FlutterSecureStorage().read(key: 'view'));
    expect(folded, contains('computer:${computers.all.single.host.id}'));
  });

  testWidgets('按项目时“N 件需要你”按对话算，在原处展开和收起；出错的直接打开对话，都看过后不再显示', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [domo('agent', title: '管家'), session('a', title: '写周报'), session('b', title: '跑测试')]
      ..activities = [activity('a', waiting: 3, text: '要发出去吗')];
    await launch(tester, [desk]);
    desk.push(activity('b', status: ExecutionStatus.failed));
    await tester.show(find.text('2 件需要你'));
    expect(need('写周报'), findsNothing);

    await tester.tapOn(find.text('2 件需要你'));
    expect(find.text('要发出去吗'), findsOneWidget);
    expect(find.text('3 件需要你'), findsOneWidget);
    final order = [
      top(tester, '管家'),
      tester.getTopLeft(find.byType(Divider).first).dy,
      top(tester, '2 件需要你'),
      tester.getTopLeft(need('写周报')).dy,
      tester.getTopLeft(need('跑测试')).dy,
      tester.getTopLeft(find.text('书房的 Mac').last).dy,
    ];
    expect(order, [...order]..sort());
    await tester.tapOn(find.text('2 件需要你'));
    expect(need('写周报'), findsNothing);

    await tester.tapOn(find.text('2 件需要你'));
    await tester.tapOn(need('跑测试'));
    expect(find.byType(SessionPage), findsOneWidget);
    expect(sheet, findsNothing);
    await tester.tapOn(find.byTooltip('返回'));
    desk.push(activity('b'));
    await tester.show(find.text('1 件需要你'));
    expect(need('跑测试'), findsNothing);
    expect(need('写周报'), findsOneWidget);
    desk.push(activity('a'));
    await tester.waitFor(() => find.textContaining('件需要你').evaluate().isEmpty);
    expect(need('写周报'), findsNothing);
    expect(find.text('写周报'), findsOneWidget);
  });

  testWidgets('按状态时“需要你”排在 Domo 后面、置顶前面，直接逐条列出，不在别的分区重复', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        for (final (id, title) in [('a', '写周报'), ('b', '订机票')])
          session(
            id,
            title: title,
            more: {
              'pin': {'scope': 'global', 'at': 1},
            },
          ),
      ]
      ..activities = [activity('a', waiting: 1)];
    await launch(tester, [desk]);
    await tester.tapOn(find.text('按状态'));
    expect(need('写周报'), findsOneWidget);
    expect(find.text('写周报'), findsOneWidget);
    final order = ['管家', '需要你 1', '写周报', '置顶', '订机票'].map((text) => top(tester, text)).toList();
    expect(order, [...order]..sort());
    desk.push(activity('a'));
    await tester.waitFor(() => find.textContaining('需要你').evaluate().isEmpty);
    expect(top(tester, '写周报'), greaterThan(top(tester, '置顶')));
  });

  testWidgets('滚到底时最后一行在新建按钮上面，按钮避开系统手势条', (tester) async {
    final desk = await start(tester);
    desk.sessions = [for (var i = 0; i < 30; i++) session('a$i', title: '任务 $i')];
    const bars = FakeViewPadding(top: 47 * 3, bottom: 48 * 3);
    tester.view
      ..padding = bars
      ..viewPadding = bars;
    await launch(tester, [desk]);
    await tester.tapOn(find.text('再显示 25 个'));
    for (final view in ['按项目', '按状态']) {
      await tester.tapOn(find.text(view));
      if (view == '按状态') await tester.tapOn(find.text('更早'));
      // 列表的总高度滚到了才算准，要滚两次。
      for (var i = 0; i < 2; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -5000));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }
      final button = tester.getRect(find.byTooltip('新对话'));
      expect(button.bottom, lessThanOrEqualTo(844 - 48));
      final last = tester.getRect(find.ancestor(of: find.text('已归档'), matching: find.byType(ListRow)));
      expect(last.bottom, inInclusiveRange(button.top - 60, button.top));
      await tester.drag(find.byType(ListView), const Offset(0, 5000));
      await tester.pump(const Duration(seconds: 1));
    }
  });

  testWidgets('长按对话：三种置顶三选一，再点取消；提醒、分组、改名、归档', (tester) async {
    final desk = await start(tester);
    desk.sessions = [
      session(
        'a',
        title: '写周报',
        more: {
          'pin': {'scope': 'global', 'at': 1},
        },
      ),
      session(
        'b',
        title: '订机票',
        more: {
          'group': {'id': 'g', 'name': '出差', 'updatedAt': 1},
        },
      ),
    ];
    await launch(tester, [desk]);

    await hold(tester, '写周报');
    await tester.tapOn(inSheet('置顶'));
    expect(find.descendant(of: sheet, matching: findLine(LineIcons.check)), findsOneWidget);
    // 只有一台电脑时不提机器置顶。
    expect(inSheet('在 书房的 Mac'), findsNothing);
    await tester.tapOn(inSheet('在 tenon'));
    expect(sheet, findsNothing);
    await hold(tester, '写周报');
    await tester.tapOn(inSheet('置顶'));
    await tester.tapOn(inSheet('全局'));

    await hold(tester, '写周报');
    await tester.tapOn(inSheet('稍后提醒'));
    await tester.tapOn(inSheet('明天早上'));

    await hold(tester, '写周报');
    await tester.tapOn(inSheet('对话分组'));
    expect(inSheet('移出分组'), findsNothing);
    await tester.tapOn(inSheet('出差'));
    await hold(tester, '订机票');
    await tester.tapOn(inSheet('对话分组'));
    await tester.tapOn(inSheet('移出分组'));

    await hold(tester, '写周报');
    await tester.tapOn(inSheet('改名'));
    await tester.enterText(find.byType(TextField), '写月报');
    await tester.tapOn(find.text('保存'));
    await hold(tester, '写周报');
    await tester.tapOn(inSheet('归档'));

    await tester.waitFor(() => updates(desk).length == 7);
    final now = DateTime.now();
    expect(updates(desk), [
      {'sessionId': 'a', 'pin': 'project'},
      {'sessionId': 'a', 'pin': null},
      {'sessionId': 'a', 'snoozedUntil': DateTime(now.year, now.month, now.day + 1, 9).millisecondsSinceEpoch},
      {
        'sessionId': 'a',
        'group': {'id': 'g', 'name': '出差'},
      },
      {'sessionId': 'b', 'group': null},
      {'sessionId': 'a', 'title': '写月报'},
      {'sessionId': 'a', 'archived': true},
    ]);
  });

  testWidgets('自选提醒时间，依次选日期和时间', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('a', title: '写周报')];
    await launch(tester, [desk]);
    await hold(tester, '写周报');
    await tester.tapOn(inSheet('稍后提醒'));
    await tester.tapOn(inSheet('自选时间…'));
    await tester.tapOn(find.text('确定'));
    await tester.tapOn(find.text('确定'));
    await tester.waitFor(() => updates(desk).isNotEmpty);
    final at = DateTime.fromMillisecondsSinceEpoch(updates(desk).single['snoozedUntil']! as int);
    expect(at.difference(DateTime.now()).inMinutes, inInclusiveRange(57, 60));
  });

  testWidgets('撤销整组稍后提醒，逐条恢复原来的提醒时间或空值', (tester) async {
    final desk = await start(tester);
    final group = chats('g', '出差');
    desk.sessions = [
      session('a', title: '订机票', more: group),
      session('b', title: '订酒店', more: {...group, 'snoozedUntil': 1}),
    ];
    await launch(tester, [desk]);
    await hold(tester, '出差');
    await tester.tapOn(inSheet('全部稍后提醒'));
    await tester.tapOn(inSheet('明天早上'));
    await tester.show(find.text('撤销'));
    await tester.tapOn(find.text('撤销'));
    await tester.waitFor(() => updates(desk).length == 4);
    expect(
      updates(desk).skip(2),
      unorderedEquals([
        {'sessionId': 'a', 'snoozedUntil': null},
        {'sessionId': 'b', 'snoozedUntil': 1},
      ]),
    );
  });

  testWidgets('整组稍后提醒只成功一部分时，成功的仍能撤销', (tester) async {
    final desk = await start(tester);
    final group = chats('g', '出差');
    desk
      ..sessions = [session('a', title: '订机票', more: group), session('b', title: '订酒店', more: group)]
      ..answer = (request) => switch (request.command) {
        UpdateSession(sessionId: 'b') => Error(
          requestId: request.requestId,
          error: const CommandError(code: 'NotFound', message: '对话不存在'),
        ),
        _ => null,
      };
    await launch(tester, [desk]);
    await hold(tester, '出差');
    await tester.tapOn(inSheet('全部稍后提醒'));
    await tester.tapOn(inSheet('明天早上'));
    await tester.show(find.textContaining('对话不存在'));
    // 失败的提示先显示，过后才轮到撤销。
    for (var i = 0; i < 8 && find.text('撤销').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.tapOn(find.text('撤销'));
    await tester.waitFor(() => updates(desk).length == 3);
    expect(updates(desk).last, {'sessionId': 'a', 'snoozedUntil': null});
  });

  const external = ImportableSession(
    runtimeId: 'codex',
    nativeSessionId: 'native',
    title: '检查 Flutter 布局',
    updatedAt: 2,
    cwd: '/work/next',
    worktree: true,
    branch: 'feat/layout',
  );

  testWidgets('导入只发给长按的电脑和项目，能搜索、按 Agent 筛选，连点只导入和打开一次', (tester) async {
    final other = await start(tester);
    other.projects = [project('app')];
    final desk = await start(tester, name: '客厅');
    desk
      ..projects = [project('server'), const Project(id: 'app', deviceId: 'host', name: '手机端', path: '/work/main')]
      ..settings = const PeerFeatures(sessionImport: true)
      ..runtimes = [runtime('codex'), runtime('claude')]
      ..answer = (request) {
        if (request.command is ListImportableSessions) {
          return Response(
            requestId: request.requestId,
            result: const ListImportableSessionsResult(
              sessions: [
                external,
                ImportableSession(
                  runtimeId: 'claude',
                  nativeSessionId: 'native',
                  title: '整理布局',
                  updatedAt: 1,
                  cwd: '/work/main',
                  worktree: false,
                ),
              ],
              failedRuntimeIds: ['grok'],
            ),
          );
        }
        if (request.command is ImportSession) {
          final imported = session('imported', title: external.title, projectId: 'wt', more: {'runtimeId': 'codex'});
          desk.changeSessions([imported]);
          return Response(requestId: request.requestId, result: imported);
        }
        return null;
      };
    final computers = await launch(tester, [other, desk]);
    await hold(tester, '手机端');
    await tester.tapOn(inSheet('导入对话…'));
    await tester.show(find.text('Codex · next · feat/layout'));
    expect(find.text('没能读取 Grok 的对话。'), findsOneWidget);
    expect(find.text('请先在终端里退出这个对话，避免两边同时写入。'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '布局 FLUTTER');
    await tester.pump();
    expect(find.text('整理布局'), findsNothing);
    expect(find.text(external.title), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tapOn(find.text('全部 Agent'));
    await tester.tapOn(find.text('Codex'));
    expect(find.text('整理布局'), findsNothing);
    await tester.tap(find.text(external.title));
    await tester.tap(find.text(external.title));
    await tester.show(find.byType(SessionPage));
    final page = tester.widget<SessionPage>(find.byType(SessionPage));
    expect(page.computer, same(computers.all.singleWhere((c) => c.host.name == '客厅')));
    expect(page.session.id, 'imported');
    expect(desk.commands.whereType<ListImportableSessions>().single.projectId, 'app');
    expect(desk.commands.whereType<ImportSession>().single.toJson(), {
      'type': 'ImportSession',
      'projectId': 'app',
      'runtimeId': 'codex',
      'nativeSessionId': 'native',
    });
    expect(other.commands.whereType<ListImportableSessions>(), isEmpty);
    expect(other.commands.whereType<ImportSession>(), isEmpty);
  });

  testWidgets('导入时区分读取失败、没有对话和导入失败，失败不打开对话', (tester) async {
    final desk = await start(tester);
    List<ImportableSession>? list;
    desk
      ..settings = const PeerFeatures(sessionImport: true)
      ..answer = (request) {
        if (request.command is ListImportableSessions && list != null) {
          return Response(
            requestId: request.requestId,
            result: ListImportableSessionsResult(sessions: list, failedRuntimeIds: const []),
          );
        }
        if (request.command is ListImportableSessions || request.command is ImportSession) {
          return Error(
            requestId: request.requestId,
            error: const CommandError(code: 'NotFound', message: '对话不存在'),
          );
        }
        return null;
      };
    await launch(tester, [desk]);
    Future<void> open() async {
      await hold(tester, 'tenon');
      await tester.tapOn(inSheet('导入对话…'));
    }

    for (final hint in ['读取对话失败', '没有可导入的对话']) {
      await open();
      await tester.show(find.text(hint));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      list = [];
    }
    list = [external];
    await open();
    await tester.tapOn(find.text(external.title));
    await tester.show(find.textContaining('导入对话失败'));
    expect(find.byType(SessionPage), findsNothing);
    expect(find.text(external.title), findsOneWidget);
  });

  for (final basic in [false, true]) {
    final reason = basic ? '基础中继' : '旧版电脑';
    testWidgets('$reason 隐藏导入入口并说明原因', (tester) async {
      final desk = await start(tester);
      if (basic) {
        desk.relayTier = RelayTier.ordinary;
        desk.settings = const PeerFeatures(sessionImport: true);
      }
      await launch(tester, [desk]);
      await hold(tester, 'tenon');
      expect(inSheet('导入对话…'), findsNothing);
      expect(find.textContaining(basic ? '基础中继不能导入对话' : '更新后才能导入对话'), findsOneWidget);
      expect(desk.commands.whereType<ListImportableSessions>(), isEmpty);
    });
  }

  testWidgets('电脑断线时隐藏导入入口并说明原因', (tester) async {
    final desk = await start(tester);
    desk.settings = const PeerFeatures(sessionImport: true);
    final computers = await launch(tester, [desk]);
    await tester.show(find.text('tenon'));
    desk.cut();
    await tester.waitFor(() => computers.all.single.status != ConnectionStatus.open);
    await hold(tester, 'tenon');
    expect(inSheet('导入对话…'), findsNothing);
    expect(inSheet('暂时连不上那台电脑'), findsOneWidget);
  });

  testWidgets('长按分组：改名、归档、解散；项目分组的新建和改名', (tester) async {
    final desk = await start(tester);
    Map<String, Object?> group(String id, String name) => {
      'group': {'id': id, 'name': name, 'updatedAt': 1},
    };
    desk.sessions = [
      session('a', title: '订机票', more: group('g', '出差')),
      session('b', title: '订酒店', more: group('g', '出差')),
      session('c', title: '写周报', projectId: 'tmp', more: group('g', '出差')),
    ];
    await launch(tester, [desk]);
    await tester.show(find.text('订机票'));
    // 不同项目又不在同一个项目分组，各列各的，只有一个成员时也有标题。
    expect(find.text('出差'), findsNWidgets(2));

    Future<void> holdGroup() async {
      await tester.longPress(find.text('出差').first);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await holdGroup();
    expect(inSheet('另有 1 个在：无项目'), findsOneWidget);
    // 成员不在一起，新建的加不进来。
    expect(inSheet('在分组里新建对话'), findsNothing);
    await tester.tapOn(inSheet('改名'));
    await tester.enterText(find.byType(TextField), '去北京');
    await tester.tapOn(find.text('保存'));
    await holdGroup();
    await tester.tapOn(inSheet('全部归档'));
    await holdGroup();
    await tester.tapOn(inSheet('解散分组'));
    await tester.waitFor(() => updates(desk).length == 5);
    expect(updates(desk), [
      {'list': 'sessions', 'groupId': 'g', 'name': '去北京'},
      for (final id in ['a', 'b', 'c']) {'sessionId': id, 'archived': true},
      {'list': 'sessions', 'groupId': 'g', 'name': null},
    ]);

    await hold(tester, 'tenon');
    await tester.tapOn(inSheet('项目分组'));
    await tester.tapOn(inSheet('新建分组…'));
    await tester.enterText(find.byType(TextField), '工作');
    await tester.tapOn(find.text('保存'));
    await tester.waitFor(() => updates(desk).length == 6);
    expect(updates(desk).last['projectId'], 'p');
    expect((updates(desk).last['group']! as Map)['name'], '工作');

    desk.projects = [
      const Project(
        id: 'p',
        deviceId: 'host',
        name: 'tenon',
        path: '/tenon',
        group: SavedGroup(id: 'w', name: '工作', updatedAt: 1),
      ),
    ];
    desk.send(const ListChanged(list: ListChangedList.projects));
    await hold(tester, '工作');
    await tester.tapOn(inSheet('解散分组'));
    await tester.waitFor(() => updates(desk).length == 7);
    expect(updates(desk).last, {'list': 'projects', 'groupId': 'w', 'name': null});
  });

  testWidgets('跨电脑的项目分组在各台电脑上面，标明电脑；加入其他电脑上的分组，改名发给每一台', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    desk
      ..projects = [project('app', group: 'w'), project('site')]
      ..sessions = [session('a', title: '改登录页', projectId: 'app', more: chats('g', '登录'))];
    other
      ..projects = [project('server', group: 'w')]
      ..sessions = [session('b', title: '改登录接口', projectId: 'server', more: chats('g', '登录'))];
    await launch(tester, [desk, other]);
    await tester.show(find.text('server'));
    expect(find.text('app'), findsOneWidget);
    // 项目分组、对话分组、成员，然后是项目，最后是电脑。
    final order = ['工作', '登录', 'app', 'site'].map((text) => top(tester, text)).toList();
    expect(order, [...order]..sort());
    expect(find.text('app · 书房的 Mac'), findsOneWidget);
    expect(find.text('server · 客厅的 Mac'), findsOneWidget);
    // 项目行尾和电脑那一行各一次。
    expect(find.text('客厅的 Mac'), findsNWidgets(2));

    await hold(tester, 'site');
    await tester.tapOn(inSheet('项目分组'));
    await tester.tapOn(inSheet('工作'));
    await hold(tester, '工作');
    await tester.tapOn(inSheet('改名'));
    await tester.enterText(find.byType(TextField), '新产品');
    await tester.tapOn(find.text('保存'));
    await tester.waitFor(() => updates(desk).length == 2 && updates(other).isNotEmpty);
    final rename = {'list': 'projects', 'groupId': 'w', 'name': '新产品'};
    expect(updates(desk), [
      {
        'projectId': 'site',
        'group': {'id': 'w', 'name': '工作'},
      },
      rename,
    ]);
    expect(updates(other), [rename]);
  });

  testWidgets('加入分组只列出同一个项目或项目分组里的，没有可选时说明原因', (tester) async {
    final desk = await start(tester);
    desk
      ..projects = [project('app', group: 'w'), project('server', group: 'w'), project('site')]
      ..sessions = [
        session('a', title: '改登录页', projectId: 'app', more: chats('g', '登录')),
        session('b', title: '改接口', projectId: 'server'),
        session('c', title: '写文案', projectId: 'site'),
      ];
    await launch(tester, [desk]);
    await hold(tester, '写文案');
    await tester.tapOn(inSheet('对话分组'));
    expect(inSheet('登录'), findsNothing);
    expect(find.textContaining('先把这两个项目放进同一个项目分组'), findsOneWidget);
    expect(inSheet('新建分组…'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    await hold(tester, '改接口');
    await tester.tapOn(inSheet('对话分组'));
    expect(find.textContaining('先把这两个项目放进同一个项目分组'), findsNothing);
    await tester.tapOn(inSheet('登录'));
    await tester.waitFor(() => updates(desk).isNotEmpty);
    expect(updates(desk).single, {
      'sessionId': 'b',
      'group': {'id': 'g', 'name': '登录'},
    });
  });

  testWidgets('项目离开项目分组前确认有几个对话退出跨项目的分组，退出后才改项目', (tester) async {
    final desk = await start(tester);
    desk
      ..projects = [project('app', group: 'w'), project('server', group: 'w')]
      ..sessions = [
        session('a', title: '改登录页', projectId: 'app', more: chats('g', '登录')),
        session('b', title: '改接口', projectId: 'server', more: chats('g', '登录')),
        session('c', title: '调颜色', projectId: 'app', more: chats('h', '界面')),
      ];
    await launch(tester, [desk]);
    Future<void> leave() async {
      await hold(tester, 'app');
      await tester.tapOn(inSheet('项目分组'));
      await tester.tapOn(inSheet('移出分组'));
      expect(find.text('把“app”移出项目分组？'), findsOneWidget);
      expect(find.textContaining('有 1 个对话'), findsOneWidget);
    }

    await leave();
    await tester.tapOn(find.text('取消'));
    expect(updates(desk), isEmpty);
    // 有对话没退成时，项目留在原来的分组。
    desk.answer = (request) => request.command is UpdateSession
        ? Error(
            requestId: request.requestId,
            error: const CommandError(code: 'Forbidden', message: '不行'),
          )
        : null;
    await leave();
    await tester.tapOn(find.text('移出分组'));
    await tester.show(find.textContaining('修改失败'));
    expect(updates(desk).map((update) => update.keys.first), ['sessionId']);
    desk
      ..answer = null
      ..commands.clear();
    await leave();
    await tester.tapOn(find.text('移出分组'));
    await tester.waitFor(() => updates(desk).length == 2);
    expect(updates(desk), [
      {'sessionId': 'a', 'group': null},
      {'projectId': 'app', 'group': null},
    ]);

    desk.commands.clear();
    await hold(tester, '工作');
    await tester.tapOn(inSheet('解散分组'));
    expect(find.text('解散“工作”？'), findsOneWidget);
    expect(find.textContaining('有 2 个对话'), findsOneWidget);
    await tester.tapOn(find.text('解散'));
    await tester.waitFor(() => updates(desk).length == 3);
    expect(updates(desk), [
      {'sessionId': 'a', 'group': null},
      {'sessionId': 'b', 'group': null},
      {'list': 'projects', 'groupId': 'w', 'name': null},
    ]);
  });

  testWidgets('按项目超过 5 条时，看过的出错对话可以收起，在跑的始终显示', (tester) async {
    final desk = await start(tester);
    final now = DateTime.now().millisecondsSinceEpoch;
    desk
      ..sessions = [for (var i = 1; i <= 8; i++) session('s$i', title: '任务 $i', updatedAt: now - i * 1000)]
      ..activities = [activity('s7', status: ExecutionStatus.failed), activity('s8', status: ExecutionStatus.running)];
    await launch(tester, [desk]);
    expect(find.text('任务 7'), findsNothing);
    expect(find.text('任务 8'), findsOneWidget);
    await tester.tapOn(find.text('再显示 2 个'));
    expect(mark('出错了'), findsOneWidget);
    await tester.tapOn(find.text('tenon'));
    expect(mark('出错了'), findsNothing);
    expect(mark('进行中'), findsOneWidget);
  });

  testWidgets('左滑对话出现稍后提醒和归档，同时只滑开一行，点这一行只收起', (tester) async {
    final desk = await start(tester);
    desk.sessions = [session('a', title: '写周报', updatedAt: 2), session('b', title: '订机票', updatedAt: 1)];
    await launch(tester, [desk]);
    // 末尾没有提醒中的对话时不显示那一项，页面上的“稍后提醒”都是滑出来的。
    expect(find.text('稍后提醒'), findsNothing);
    await swipe(tester, '写周报');
    expect(find.text('稍后提醒'), findsOneWidget);
    await swipe(tester, '订机票');
    expect(find.text('归档'), findsOneWidget);
    await tapOpened(tester, '订机票');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('归档'), findsNothing);
    expect(find.byType(SessionPage), findsNothing);

    await swipe(tester, '写周报');
    await tester.tapOn(find.text('稍后提醒'));
    await tester.tapOn(inSheet('1 小时后'));
    await swipe(tester, '订机票');
    await tester.tapOn(find.text('归档'));
    await tester.waitFor(() => updates(desk).length == 2);
    expect(updates(desk).first.keys, ['sessionId', 'snoozedUntil']);
    expect(updates(desk).last, {'sessionId': 'b', 'archived': true});
  });

  testWidgets('旧版电脑只有全局置顶，用 pinned 读写，没有提醒和分组', (tester) async {
    final desk = await start(tester);
    desk
      ..organizes = false
      ..sessions = [session('a', title: '写周报', pinned: true), session('b', title: '订机票')];
    await launch(tester, [desk]);
    await hold(tester, '写周报');
    for (final text in ['稍后提醒', '对话分组']) {
      expect(inSheet(text), findsNothing);
    }
    await tester.tapOn(inSheet('取消置顶'));
    await hold(tester, '订机票');
    await tester.tapOn(inSheet('置顶'));
    expect(sheet, findsNothing);
    await tester.waitFor(() => updates(desk).length == 2);
    expect(updates(desk), [
      {'sessionId': 'a', 'pinned': false},
      {'sessionId': 'b', 'pinned': true},
    ]);
    await swipe(tester, '订机票');
    expect(find.text('归档'), findsOneWidget);
    expect(find.text('稍后提醒'), findsNothing);
    await tapOpened(tester, '订机票');
    await tester.pump(const Duration(seconds: 1));
    await tester.longPress(find.text('tenon').last);
    await tester.pump(const Duration(seconds: 1));
    expect(inSheet('编辑项目'), findsOneWidget);
    expect(inSheet('项目分组'), findsNothing);
  });

  testWidgets('Domo 长按只有开话题和设置，话题没有提醒和分组，Domo 派出的置顶后有，子 Agent 不占行', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        session('topic', title: '搬家', projectId: 'tmp', more: {'topicOf': 'agent'}),
        session(
          'job',
          title: '查价格',
          pinned: true,
          more: {
            'delegatedFrom': {'sessionId': 'agent', 'delegationId': 'd'},
          },
        ),
        session('helper', title: '比较', parent: 'job'),
      ];
    await launch(tester, [desk]);
    await tester.show(find.text('1 个话题'));
    await tester.tapOn(find.bySemanticsLabel('“管家”的子对话'));
    expect(find.bySemanticsLabel('“查价格”的子对话'), findsNothing);
    for (final (title, items) in [
      ('管家', ['开话题', 'Domo 设置']),
      ('搬家', ['改名', '归档']),
      ('查价格', ['改名', '置顶', '稍后提醒', '对话分组', '归档']),
    ]) {
      await hold(tester, title);
      for (final text in ['开话题', 'Domo 设置', '改名', '置顶', '稍后提醒', '对话分组', '归档']) {
        expect(inSheet(text), items.contains(text) ? findsOneWidget : findsNothing, reason: '$title $text');
      }
      await tester.tapAt(const Offset(10, 10));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('比较'), findsNothing);
  });

  testWidgets('Domo 左滑不出现归档，长按开话题使用 chatPlus 图标，不支持 topics 时只显示设置', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        session('topic', title: '搬家', projectId: 'tmp', more: {'topicOf': 'agent'}),
      ];
    final oldDesk = await start(tester, name: '旧电脑');
    oldDesk
      ..coordinator = 'lead'
      ..topics = false
      ..sessions = [domo('old-agent', title: '旧管家')];
    await launch(tester, [desk, oldDesk]);
    await tester.show(find.text('1 个话题'));
    await swipe(tester, '管家');
    expect(find.text('归档'), findsNothing);
    expect(find.text('稍后提醒'), findsNothing);

    await tester.tapOn(find.bySemanticsLabel('“管家”的子对话'));
    await swipe(tester, '搬家');
    expect(find.text('归档'), findsOneWidget);
    await tapOpened(tester, '搬家');
    await tester.pump(const Duration(seconds: 1));

    await hold(tester, '管家');
    final openTopicRow = find.ancestor(of: inSheet('开话题'), matching: find.byType(InkWell));
    final icon = tester.widget<LineIcon>(find.descendant(of: openTopicRow, matching: find.byType(LineIcon)));
    expect(icon.icon, LineIcons.chatPlus);
    await tester.tapOn(inSheet('开话题'));
    await tester.show(find.text('新话题'));
    await tester.tapOn(find.byTooltip('返回'));
    await tester.show(find.text('旧管家'));

    await hold(tester, '旧管家');
    expect(inSheet('开话题'), findsNothing);
    expect(inSheet('Domo 设置'), findsOneWidget);
    expect(inSheet('改名'), findsNothing);
    expect(inSheet('归档'), findsNothing);
  });

  testWidgets('Domo 两行：名字和电脑名，电脑给的文字和话题数，两种视图一样', (tester) async {
    final desk = await start(tester);
    final at = DateTime.now().subtract(const Duration(days: 3)).millisecondsSinceEpoch;
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家', updatedAt: at),
        session('t1', title: '搬家', projectId: 'tmp', updatedAt: at, more: {'topicOf': 'agent'}),
        session('t2', title: '装修', projectId: 'tmp', updatedAt: at, more: {'topicOf': 'agent'}),
        domo('other', title: '发版', updatedAt: at),
        session(
          'job',
          title: '打包',
          more: {
            'delegatedFrom': {'sessionId': 'other', 'delegationId': 'd'},
          },
        ),
      ]
      ..activities = [activity('agent', status: ExecutionStatus.completed, updatedAt: at, text: '两边都谈好了')];
    await launch(tester, [desk]);
    await tester.show(find.text('两边都谈好了'));
    Finder row(String title) => find.ancestor(of: find.text(title), matching: find.byType(TallRow));
    Finder inRow(String title, String text) => find.descendant(of: row(title), matching: find.text(text));

    void check() {
      for (final title in ['管家', '发版']) {
        expect(inRow(title, '书房的 Mac'), findsOneWidget);
        expect(inRow(title, '3d'), findsOneWidget);
        final avatar = find.descendant(of: row(title), matching: find.byType(DomoAvatar));
        expect(tester.widget<DomoAvatar>(avatar).mood, AvatarMood.idle);
      }
      expect(tester.getCenter(find.text('2 个话题')).dy, tester.getCenter(find.text('两边都谈好了')).dy);
      // 电脑没给文字时，电脑名写在第二行。
      expect(tester.getCenter(inRow('发版', '书房的 Mac')).dy, greaterThan(tester.getBottomLeft(find.text('发版')).dy));
      expect(find.textContaining('派出'), findsNothing);
    }

    check();
    await tester.tapOn(find.text('按状态'));
    check();
    await tester.tapOn(find.text('按项目'));

    // 话题图标的占位对齐 Domo 的名字。
    await tester.tapOn(find.bySemanticsLabel('“管家”的子对话'));
    final topic = find.ancestor(of: find.text('搬家'), matching: find.byType(ListRow));
    expect(
      tester.getCenter(find.descendant(of: topic, matching: find.byType(HarnessMark))).dx,
      tester.getTopLeft(find.text('管家')).dx + tester.element(topic).sizes.icon / 2,
    );
  });

  testWidgets('还没有 Domo 时，新建说明和下面的对话对齐', (tester) async {
    final desk = await start(tester);
    desk
      ..collaboration = true
      ..coordinator = 'lead'
      ..sessions = [session('a', title: '写周报', updatedAt: DateTime.now().millisecondsSinceEpoch)];
    await launch(tester, [desk]);
    await tester.tapOn(find.text('按状态'));
    final hint = find.text('新建你的第一个 Domo');
    await tester.show(hint);
    expect(tester.getTopLeft(hint).dx, tester.getTopLeft(find.text('写周报')).dx);
    expect(tester.getCenter(find.byType(DomoAvatar)).dx, tester.getCenter(find.byType(TaskFace)).dx);
  });

  testWidgets('状态视图的对话写明项目、分支和电脑，窄了先缩短分支；带项目头像和 Agent 图标', (tester) async {
    final desk = await start(tester, name: 'Mac');
    final now = DateTime.now();
    desk
      ..projects = [
        const Project(
          id: 'p',
          deviceId: 'host',
          name: 'my-web',
          path: '/my-web',
          repository: ProjectRepository(
            id: 'r',
            root: '/my-web',
            worktree: false,
            branch: 'feat/a-branch-with-a-very-long-name',
          ),
        ),
      ]
      ..sessions = [session('a', title: '写周报', updatedAt: now.millisecondsSinceEpoch)];
    await launch(tester, [desk]);
    await tester.tapOn(find.text('按状态'));
    final row = find.byType(TallRow);
    Finder inRow(Finder finder) => find.descendant(of: row, matching: finder);
    expect(inRow(find.text('We')), findsOneWidget);
    expect(inRow(find.byType(HarnessMark)), findsOneWidget);
    expect(inRow(find.textContaining(RegExp(r'^\d\d:\d\d$'))), findsOneWidget);
    bool cut(String text) => tester
        .renderObject<RenderParagraph>(find.descendant(of: inRow(find.text(text)), matching: find.byType(RichText)))
        .didExceedMaxLines;
    expect(cut('my-web'), isFalse);
    expect(cut('Mac'), isFalse);
    expect(cut('feat/a-branch-with-a-very-long-name'), isTrue);
  });

  testWidgets('项目上传的头像按图片 ID 读取，文件夹里是小圆图；旧版电脑不读', (tester) async {
    final desk = await start(tester);
    const picture = Project(
      id: 'p',
      deviceId: 'host',
      name: 'tenon',
      path: '/tenon',
      avatar: AvatarImage(id: 'one'),
    );
    desk
      ..projects = [picture]
      ..projectImages['p'] = AvatarData(id: 'one', mimeType: AvatarDataMimeType.imagePng, data: base64Encode(pixel))
      ..sessions = [session('a', title: '写周报')];
    final old = await start(tester, name: '客厅的 Mac');
    old
      ..projectAvatars = false
      ..projects = [picture];
    final computers = await launch(tester, [desk, old]);
    await tester.waitFor(() => computers.all.first.imageOf(picture) != null);
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is ResizeImage &&
            (widget.image as ResizeImage).imageProvider is MemoryImage,
      ),
      findsOneWidget,
    );
    expect(desk.commands.whereType<ReadProjectAvatar>(), hasLength(1));
    expect(old.commands.whereType<ReadProjectAvatar>(), isEmpty);
    desk.send(const ListChanged(list: ListChangedList.projects));
    await tester.waitFor(() => desk.commands.whereType<ListProjects>().length == 2);
    await tester.pump();
    expect(desk.commands.whereType<ReadProjectAvatar>(), hasLength(1));
  });

  testWidgets('Domo 的头像和行尾状态一致：等处理、没看过的出错、在跑、后台、闲置，读屏能读到', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        session(
          'job',
          title: '打包',
          more: {
            'delegatedFrom': {'sessionId': 'agent', 'delegationId': 'd'},
          },
        ),
      ]
      ..activities = [activity('agent', status: ExecutionStatus.failed, updatedAt: 1, text: '额度用完了')];
    final computers = await launch(tester, [desk]);
    await tester.show(find.text('额度用完了'));
    final row = find.byType(TallRow);
    Finder own(String label) => find.descendant(of: row, matching: mark(label));
    AvatarMood mood() => tester.widget<DomoAvatar>(find.byType(DomoAvatar)).mood;
    // 第一次读到时已有的出错算看过。
    expect((mood(), own('出错了').evaluate().length), (AvatarMood.idle, 1));

    desk.push(activity('agent', status: ExecutionStatus.running, waiting: 1, updatedAt: 2, text: '要推送吗？'));
    await tester.show(own('等你处理'));
    expect(mood(), AvatarMood.needs);
    expect(find.text('要推送吗？'), findsOneWidget);
    desk.push(activity('agent', status: ExecutionStatus.running, updatedAt: 2));
    await tester.show(own('进行中'));
    expect(mood(), AvatarMood.working);
    desk.push(activity('agent', status: ExecutionStatus.failed, updatedAt: 3));
    await tester.show(own('出错了'));
    expect(mood(), AvatarMood.error);
    computers.all.single.markSeen(computers.all.single.activityOf('agent'));
    await tester.pump();
    expect(mood(), AvatarMood.idle);
    desk
      ..push(activity('job', status: ExecutionStatus.running, updatedAt: 3))
      ..push(activity('agent', status: ExecutionStatus.completed, updatedAt: 4));
    await tester.show(own('后台还在运行'));
    expect(mood(), AvatarMood.working);
  });

  testWidgets('Domo 自己要处理的只标在它那一行，不在“需要你”里重复；它的话题照常计入', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        session('topic', title: '搬家', projectId: 'tmp', more: {'topicOf': 'agent'}),
      ]
      ..activities = [activity('agent', waiting: 2)];
    await launch(tester, [desk]);
    await tester.show(mark('等你处理'));
    expect(find.textContaining('需要你'), findsNothing);
    await tester.tapOn(find.text('按状态'));
    expect(mark('等你处理'), findsOneWidget);
    expect(find.textContaining('需要你'), findsNothing);

    desk.push(activity('topic', waiting: 1));
    await tester.show(find.text('需要你 1'));
    expect(need('管家'), findsNothing);
    expect(need('搬家'), findsOneWidget);
    expect(find.text('“管家”的话题'), findsOneWidget);
  });

  testWidgets('上传的头像按图片 ID 只读一次，换了才重读；读不到时显示默认形象，下次再试', (tester) async {
    final desk = await start(tester);
    AvatarData image(String id) => AvatarData(id: id, mimeType: AvatarDataMimeType.imagePng, data: 'iVBORw0KGgo=');
    Session agent(String id, String image) => domo(id, title: id, avatar: {'type': 'image', 'id': image});
    desk
      ..coordinator = 'lead'
      ..avatars['a'] = image('one')
      ..sessions = [agent('a', 'one'), agent('b', 'lost')];
    await launch(tester, [desk]);
    List<String> reads() => [
      for (final command in desk.commands)
        if (command case ReadAvatar(:final sessionId)) sessionId,
    ];
    Uint8List? shown(String id) =>
        tester.widgetList<DomoAvatar>(find.byType(DomoAvatar)).firstWhere((avatar) => avatar.id == id).image;
    await tester.waitFor(() => shown('a') != null && reads().length == 2);
    expect(shown('b'), isNull);
    expect(find.textContaining('No uploaded'), findsNothing);
    final first = shown('a');

    desk.changeSessions([agent('b', 'lost'), agent('a', 'one'), session('c', title: '新任务')]);
    await tester.show(find.text('新任务'));
    await tester.waitFor(() => reads().length == 3);
    expect(reads().last, 'b');
    expect(shown('a'), same(first));

    desk.avatars['a'] = image('two');
    desk.avatars['b'] = image('lost');
    desk.changeSessions([agent('a', 'two'), agent('b', 'lost')]);
    await tester.waitFor(() => reads().length == 5 && shown('a') != null && shown('b') != null);
    expect(shown('a'), isNot(same(first)));
  });

  testWidgets('旧版电脑没有头像和第二行的文字，Domo 显示默认形象，不读图片', (tester) async {
    final desk = await start(tester);
    desk
      ..organizes = false
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家', avatar: {'type': 'image', 'id': 'x'}),
      ];
    await launch(tester, [desk]);
    await tester.show(find.byType(TallRow));
    expect(find.descendant(of: find.byType(DomoAvatar), matching: find.byType(Image)), findsNWidgets(6));
    expect(desk.commands.whereType<ReadAvatar>(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('状态视图的开关重启后保留，“稍后提醒”和“更早”一次只展开一个，范围在设置里改', (tester) async {
    final desk = await start(tester);
    final now = DateTime.now();
    int ago(Duration duration) => now.subtract(duration).millisecondsSinceEpoch;
    desk
      ..sessions = [
        session('run', title: '跑测试', updatedAt: ago(Duration.zero)),
        session('old', title: '上周的事', updatedAt: ago(const Duration(days: 7))),
        session('yesterday', title: '四十小时前', updatedAt: ago(const Duration(hours: 40))),
        session('later', title: '回头再看', more: {'snoozedUntil': now.millisecondsSinceEpoch + 7200000}),
        // 状态视图不显示分组。
        for (final id in ['m', 'n'])
          session(id, title: '同组 $id', updatedAt: ago(Duration.zero), more: chats('g', '出差')),
      ]
      ..activities = [activity('run', status: ExecutionStatus.running)];
    final computers = await launch(tester, [desk]);
    expect(find.text('更早'), findsNothing);
    await tester.tapOn(find.text('按状态'));
    expect(find.text('运行中 1'), findsOneWidget);
    expect(find.text('四十小时前'), findsNothing);
    expect(find.textContaining('同组'), findsNWidgets(2));
    expect(find.text('出差'), findsNothing);

    await tester.tapOn(find.text('更早'));
    expect(find.text('上周的事'), findsOneWidget);
    await tester.tapOn(find.text('稍后提醒'));
    expect(find.text('回头再看'), findsOneWidget);
    expect(find.text('上周的事'), findsNothing);

    await tester.tapOn(find.byTooltip('设置'));
    await tester.tapOn(find.text('外观'));
    await tester.drag(find.byType(ListView).last, const Offset(0, -2000));
    await tester.pump(const Duration(seconds: 1));
    await tester.tapOn(find.text('最近范围'));
    await tester.tapOn(inSheet('最近 48 小时'));
    await tester.tapOn(find.byTooltip('返回'));
    await tester.tapOn(find.byTooltip('返回'));
    expect(find.text('最近 48 小时'), findsOneWidget);
    expect(find.text('四十小时前'), findsOneWidget);
    expect(computers.view.activity, isTrue);
  });

  testWidgets('状态视图的“运行中”超过 5 条时收起其余，能收起的不足 2 条时全部显示；按项目时在跑的始终显示', (tester) async {
    final desk = await start(tester);
    final now = DateTime.now().millisecondsSinceEpoch;
    void run(int count) => desk
      ..sessions = [for (var i = 1; i <= count; i++) session('s$i', title: '任务 $i', updatedAt: now - i * 1000)]
      ..activities = [for (var i = 1; i <= count; i++) activity('s$i', status: ExecutionStatus.running)];
    run(7);
    await launch(tester, [desk]);
    expect(find.textContaining('任务 '), findsNWidgets(7));
    await tester.tapOn(find.text('按状态'));
    expect(find.text('运行中 7'), findsOneWidget);
    expect(find.textContaining('任务 '), findsNWidgets(5));
    expect(find.text('任务 6'), findsNothing);
    await tester.tapOn(find.text('再显示 2 个'));
    expect(find.textContaining('任务 '), findsNWidgets(7));
    await tester.tapOn(find.text('收起'));
    expect(find.textContaining('任务 '), findsNWidgets(5));

    run(6);
    desk.changeSessions(desk.sessions);
    await tester.show(find.text('运行中 6'));
    expect(find.textContaining('任务 '), findsNWidgets(6));
    expect(find.textContaining('再显示'), findsNothing);
  });

  testWidgets('状态视图里原生待办归属父对话，处理后父对话回到运行中', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [session('a', title: '写周报'), session('b', title: '查数据', parent: 'a')]
      ..activities = [activity('a', status: ExecutionStatus.running), activity('b', waiting: 1)];
    await launch(tester, [desk]);
    await tester.tapOn(find.text('按状态'));
    expect(find.text('需要你 1'), findsOneWidget);
    expect(find.text('运行中 1'), findsNothing);
    expect(find.text('查数据'), findsNothing);
    expect(need('写周报'), findsOneWidget);
    expect(find.text('写周报'), findsOneWidget);
    expect(mark('等你处理'), findsOneWidget);
    desk.push(activity('b'));
    await tester.show(find.text('运行中 1'));
    expect(need('写周报'), findsNothing);
    expect(find.text('写周报'), findsOneWidget);
    expect(find.bySemanticsLabel('“写周报”的子对话'), findsNothing);
  });

  testWidgets('到了提醒时间自己回到原处，打开看过并返回后清除', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [
        session('a', title: '写周报', more: {'snoozedUntil': DateTime.now().millisecondsSinceEpoch + 1500}),
      ]
      ..items['a'] = [agent('m', '写好了', status: ItemStatus.completed)];
    await launch(tester, [desk]);
    expect(find.text('写周报'), findsNothing);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1600)));
    await tester.pump(const Duration(seconds: 2));
    await tester.show(find.text('写周报'));
    expect(mark('未读'), findsOneWidget);
    expect(updates(desk), isEmpty);

    await tester.tapOn(find.text('写周报'));
    await tester.show(find.text('写好了'));
    await tester.tapOn(find.byTooltip('返回'));
    await tester.waitFor(() => updates(desk).isNotEmpty);
    expect(updates(desk).single, {'sessionId': 'a', 'snoozedUntil': null});
  });

  testWidgets('到期的对话被别的对话盖住时不算离开，返回或被换掉时各清除一次提醒', (tester) async {
    final desk = await start(tester);
    desk
      ..sessions = [
        for (final (id, title) in [('a', '写周报'), ('b', '订机票')]) session(id, title: title, more: {'snoozedUntil': 1}),
        session('c', title: '查资料'),
      ]
      ..items['a'] = [agent('m', '[去看](tenon://session/c)')]
      ..items['b'] = [agent('n', '订好了')]
      ..items['c'] = [agent('o', '查到了')];
    final computer = (await launch(tester, [desk])).all.first;
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }

    await tester.tapOn(find.text('写周报'));
    await tester.tapOn(find.text('去看'));
    await tester.show(find.text('查到了'));
    await settle();
    expect(updates(desk), isEmpty);
    await tester.tapOn(find.byTooltip('返回'));
    await tester.tapOn(find.byTooltip('返回'));
    await settle();
    expect(updates(desk), [
      {'sessionId': 'a', 'snoozedUntil': null},
    ]);

    await tester.tapOn(find.text('订机票'));
    await tester.show(find.text('订好了'));
    SessionPage.open(tester.element(find.text('订好了')), computer, computer.sessions!.last, replace: true);
    await settle();
    await tester.show(find.text('查到了'));
    await tester.tapOn(find.byTooltip('返回'));
    await settle();
    expect(updates(desk).skip(1), [
      {'sessionId': 'b', 'snoozedUntil': null},
    ]);
  });

  testWidgets('已归档在单独一页，能搜索、打开和恢复；搜索页按标题找', (tester) async {
    final desk = await start(tester);
    desk.sessions = [
      session('a', title: '写周报'),
      session('x', title: '旧方案', more: {'archived': true}),
      session('y', title: '旧报价', more: {'archived': true}),
    ];
    await launch(tester, [desk]);
    expect(find.text('旧方案'), findsNothing);
    await tester.tapOn(find.text('已归档'));
    await tester.show(find.text('旧方案'));
    expect(find.text('写周报'), findsNothing);
    await tester.enterText(find.byType(TextField), '报价');
    await tester.pump();
    expect(find.text('旧方案'), findsNothing);
    await tester.tapOn(find.text('旧报价'));
    expect(find.byType(SessionPage), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回'));
    await tester.tapOn(find.text('恢复'));
    await tester.waitFor(() => updates(desk).isNotEmpty);
    expect(updates(desk).single, {'sessionId': 'y', 'archived': false});
    desk.changeSessions([session('a', title: '写周报'), session('y', title: '旧报价')]);
    await tester.show(find.text('还没有归档的对话'));
    await tester.tapOn(find.byTooltip('返回'));

    await tester.tapOn(find.byTooltip('搜索'));
    await tester.enterText(find.byType(TextField), '周报');
    await tester.pump();
    expect(find.text('旧报价'), findsNothing);
    await tester.tapOn(find.descendant(of: find.byType(ListView).last, matching: find.text('写周报')));
    expect(find.byType(SessionPage), findsOneWidget);
  });

  testWidgets('窄屏和最大字号下不溢出，标题仍看得到', (tester) async {
    final desk = await start(tester, name: '放在书房里的那台名字很长的 Mac');
    final other = await start(tester, name: '客厅的 Mac');
    final now = DateTime.now().millisecondsSinceEpoch;
    desk
      ..sessions = [
        session(
          'a',
          title: '一个标题很长很长的任务，说了好多好多事情',
          updatedAt: now,
          more: {
            'group': {'id': 'g', 'name': '名字也很长的一个分组', 'updatedAt': 1},
          },
        ),
        session(
          'b',
          title: '同组的另一个标题也很长的任务',
          updatedAt: now,
          more: {
            'group': {'id': 'g', 'name': '名字也很长的一个分组', 'updatedAt': 1},
          },
        ),
        session('c', title: '子 Agent 做的事情也有很长的标题', parent: 'a', updatedAt: now),
        session('d', title: '到了提醒时间的任务', more: {'snoozedUntil': now - 1000}),
        domo('agent', title: '名字很长很长的一个 Domo', updatedAt: now),
        session('topic', title: '搬家', projectId: 'tmp', more: {'topicOf': 'agent'}),
        session('ask', title: '等你决定的任务标题也很长很长很长', updatedAt: now),
      ]
      ..coordinator = 'lead'
      ..activities = [
        activity('a', status: ExecutionStatus.running),
        activity('ask', waiting: 2, text: '要决定的事情写得也很长很长很长'),
        activity('agent', status: ExecutionStatus.running, text: '正在做的事情也写得很长很长很长'),
      ];
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await launch(tester, [desk, other]);
    tester.view.physicalSize = const Size(320 * 3, 568 * 3);
    await tester.pump();
    await tester.tapOn(find.text('按状态'));
    await tester.tapOn(find.text('按项目'));
    await tester.tapOn(find.text('1 件需要你'));
    expect(tester.getSize(find.textContaining('名字很长很长')).width, greaterThan(60));
    await tester.scrollUntilVisible(find.textContaining('一个标题很长'), 100, scrollable: find.byType(Scrollable).first);
    expect(tester.getSize(find.textContaining('一个标题很长')).width, greaterThan(60));
    // 滚到新建按钮上面。
    await Scrollable.ensureVisible(tester.element(find.textContaining('一个标题很长')), alignment: 0.3);
    await tester.pump();
    await hold(tester, '一个标题很长很长的任务，说了好多好多事情');
    await tester.tapOn(inSheet('稍后提醒'));
    // 溢出会作为异常让测试失败。
    expect(tester.takeException(), isNull);
  });

  Map<String, Object?> from(String id) => {
    'delegatedFrom': {'sessionId': id, 'delegationId': 'd-$id'},
  };

  /// 从 Domo 的对话进入它委派的任务。
  Future<void> openSent(WidgetTester tester, String name) async {
    await tester.tapOn(find.text(name));
    await tester.tapOn(find.byTooltip('委派的任务'));
  }

  testWidgets('Domo 派出的不在两种视图里，从它的对话进去按状态列出，点开进入那个对话', (tester) async {
    final desk = await start(tester);
    final now = DateTime.now().millisecondsSinceEpoch;
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        session('ask', title: '发新版', more: from('agent')),
        session('run', title: '写文案', more: from('agent')),
        for (var i = 1; i <= 8; i++) session('done$i', title: '旧活 $i', updatedAt: now - i * 1000, more: from('agent')),
        session('mine', title: '写周报', updatedAt: now),
      ]
      ..activities = [
        activity('ask', waiting: 1),
        activity('run', status: ExecutionStatus.running),
        activity('done1', status: ExecutionStatus.completed),
        activity('done2', status: ExecutionStatus.failed),
      ];
    await launch(tester, [desk]);
    void hidden() {
      expect(find.text('写周报'), findsOneWidget);
      for (final title in ['发新版', '写文案', '旧活 1']) {
        expect(find.text(title), findsNothing);
      }
    }

    await tester.show(find.text('1 件需要你'));
    hidden();
    await tester.tapOn(find.text('按状态'));
    // 等用户处理的仍在“需要你”里，写明由谁派出。
    expect(need('发新版'), findsOneWidget);
    expect(find.text('由“管家”委派'), findsOneWidget);
    expect(find.text('写周报'), findsOneWidget);
    for (final title in ['写文案', '旧活 1']) {
      expect(find.text(title), findsNothing);
    }

    await openSent(tester, '管家');
    for (final text in ['等你决定 1', '进行中 1', '已结束 8', '等你', '运行中', '完成', '出错', '旧活 5']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('旧活 6'), findsNothing);
    await tester.scrollUntilVisible(find.text('再显示 3 个'), 200, scrollable: find.byType(Scrollable).last);
    await tester.tapOn(find.text('再显示 3 个'));
    expect(find.text('旧活 8'), findsOneWidget);

    desk.push(activity('run', status: ExecutionStatus.completed));
    await tester.show(find.text('已结束 9'));
    await tester.scrollUntilVisible(find.text('发新版'), -200, scrollable: find.byType(Scrollable).last);
    await tester.tapOn(find.text('发新版'));
    expect(tester.widget<SessionPage>(find.byType(SessionPage).last).session.id, 'ask');
    // 只有 Domo 的对话有入口。
    expect(find.byTooltip('委派的任务'), findsNothing);
  });

  testWidgets('还没派出过时说明，断线时写明是上次同步的，不再显示进行中', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [domo('agent', title: '管家')];
    await launch(tester, [desk]);
    await openSent(tester, '管家');
    expect(find.text('还没有委派任务'), findsOneWidget);

    desk
      ..activities = [activity('run', status: ExecutionStatus.running)]
      ..changeSessions([domo('agent', title: '管家'), session('run', title: '写文案', more: from('agent'))]);
    await tester.show(find.text('进行中 1'));
    expect(find.text('运行中'), findsOneWidget);
    desk.cut();
    await tester.waitOffline();
    expect(find.textContaining('正在重连'), findsNothing);
    expect(find.text('运行中'), findsNothing);
    expect(find.text('未同步'), findsOneWidget);
    expect(find.text('未同步 1'), findsOneWidget);
    expect(find.textContaining('进行中'), findsNothing);
    expect(find.textContaining('已结束'), findsNothing);
  });

  testWidgets('委派的任务在同一项目里又派出的也单独列出，点开进入那个对话', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        session('a', title: '发新版', more: from('agent')),
        session('b', title: '查尺寸', more: from('a')),
      ]
      ..activities = [activity('b', status: ExecutionStatus.running)];
    await launch(tester, [desk]);
    await openSent(tester, '管家');
    expect(find.text('发新版'), findsOneWidget);
    await tester.tapOn(find.text('查尺寸'));
    expect(tester.widget<SessionPage>(find.byType(SessionPage).last).session.id, 'b');
  });

  for (final language in ['zh', 'en']) {
    testWidgets('窄屏大字号下，派出方、等处理的事、状态和项目名都写全（$language）', (tester) async {
      final desk = await start(tester);
      desk
        ..coordinator = 'lead'
        ..sessions = [
          domo('agent', title: 'Butler'),
          session('job', title: 'Ship 0.9 to the stores', more: from('agent')),
        ]
        ..activities = [activity('job', waiting: 1, text: 'Submit it now?')];
      await launch(tester, [desk]);
      tester.view.physicalSize = const Size(360, 800) * tester.view.devicePixelRatio;
      tester.platformDispatcher
        ..localesTestValue = [Locale(language)]
        ..textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pump();
      final strings = lookupStrings(Locale(language));
      void whole(String text) {
        expect(find.text(text), findsOneWidget);
        final paragraph = find.descendant(of: find.text(text), matching: find.byType(RichText));
        expect(tester.renderObject<RenderParagraph>(paragraph).didExceedMaxLines, isFalse, reason: text);
      }

      await tester.tapOn(find.text(strings.needsCount(1)));
      whole(strings.dispatchedBy('Butler'));
      whole('Submit it now?');

      await tester.tapOn(find.text('Butler'));
      await tester.tapOn(find.byTooltip(strings.domoTasks));
      whole(strings.chatLinkStatus('waiting'));
      whole('tenon');
    });
  }

  /// 拒绝归档 [running] 里的对话，值是后台命令所在的对话。确认停掉的照常归档。
  void refuse(FakeDesk desk, Map<String, String> running) => desk.answer = (request) => switch (request.command) {
    UpdateSession(:final sessionId, archived: true, :final stopBackground)
        when stopBackground != true && running.containsKey(sessionId) =>
      Error(
        requestId: request.requestId,
        error: CommandError(
          code: 'BackgroundRunning',
          message: 'Background work is still running',
          sessionId: running[sessionId],
        ),
      ),
    _ => null,
  };

  testWidgets('归档时后台命令还在跑先提示，取消就不动，确认后停掉再归档', (tester) async {
    final desk = await start(tester);
    desk.sessions = [
      session('a', title: '跑测试', more: {'background': true}),
    ];
    refuse(desk, {'a': 'a'});
    await launch(tester, [desk]);
    await tester.show(mark('后台还在运行'));
    Future<void> archive() async {
      await hold(tester, '跑测试');
      await tester.tapOn(inSheet('归档'));
      await tester.show(find.text('停止后台命令并归档？'));
    }

    await archive();
    expect(find.textContaining('“跑测试”：后台还在运行'), findsOneWidget);
    await tester.tapOn(find.text('取消'));
    expect(updates(desk), [
      {'sessionId': 'a', 'archived': true},
    ]);

    await archive();
    await tester.tapOn(find.text('停止并归档'));
    await tester.waitFor(() => updates(desk).length == 3);
    expect(updates(desk).last, {'sessionId': 'a', 'archived': true, 'stopBackground': true});
    await tester.show(find.text('撤销'));
  });

  testWidgets('归档一组时只有后台还在运行的要确认，命令在子 Agent 里的写明在哪里', (tester) async {
    final desk = await start(tester);
    desk.sessions = [
      session('a', title: '写周报', more: chats('g', '周末')),
      session('b', title: '跑测试', more: chats('g', '周末')),
      session('kid', title: '看日志', parent: 'b'),
    ];
    refuse(desk, {'b': 'kid'});
    await launch(tester, [desk]);
    await hold(tester, '周末');
    await tester.tapOn(inSheet('全部归档'));
    await tester.show(find.textContaining('“跑测试”：“看日志”里的后台命令还在运行'));
    expect(find.textContaining('“写周报”'), findsNothing);
    await tester.tapOn(find.text('停止并归档'));
    await tester.waitFor(() => updates(desk).length == 3);
    expect(updates(desk).last, {'sessionId': 'b', 'archived': true, 'stopBackground': true});
  });

  testWidgets('归档 Domo 委派的任务不另外确认，后台命令还在跑时也只提示一次', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        session('job', title: '查价格', more: from('agent')),
        session('bg', title: '跑测试', more: {...from('agent'), 'background': true}),
      ];
    refuse(desk, {'bg': 'bg'});
    await launch(tester, [desk]);
    await openSent(tester, '管家');
    await hold(tester, '查价格');
    for (final text in ['改名', '置顶', '归档']) {
      expect(inSheet(text), findsOneWidget);
    }
    expect(inSheet('稍后提醒'), findsNothing);
    await tester.tapOn(inSheet('归档'));
    await tester.waitFor(() => updates(desk).isNotEmpty);
    expect(updates(desk).single, {'sessionId': 'job', 'archived': true});
    expect(find.byType(Dialog), findsNothing);

    await hold(tester, '跑测试');
    await tester.tapOn(inSheet('归档'));
    await tester.show(find.text('停止后台命令并归档？'));
    await tester.tapOn(find.text('停止并归档'));
    await tester.waitFor(() => updates(desk).length == 3);
    expect(updates(desk).last, {'sessionId': 'bg', 'archived': true, 'stopBackground': true});
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('旧版电脑不能归档时没有“已归档”，长按不弹菜单', (tester) async {
    final desk = await start(tester);
    desk
      ..organizes = false
      ..manages = false
      ..sessions = [session('a', title: '写周报')];
    await launch(tester, [desk]);
    await tester.show(find.text('写周报'));
    expect(find.text('已归档'), findsNothing);
    await hold(tester, '写周报');
    expect(sheet, findsNothing);
  });

  testWidgets('状态视图里 Domo 的头像更大，对话的在同一列居中，名字左缘对齐', (tester) async {
    final desk = await start(tester);
    final now = DateTime.now().millisecondsSinceEpoch;
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家', updatedAt: now),
        session('a', title: '写周报', updatedAt: now),
        session('b', title: '续费', more: {'snoozedUntil': now + 3600000}),
      ];
    await launch(tester, [desk]);
    await tester.tapOn(find.text('按状态'));
    await tester.tapOn(find.text('稍后提醒'));
    Finder row(String title) => find.ancestor(of: find.text(title), matching: find.byType(TallRow));
    Rect face(String title) => tester.getRect(find.descendant(of: row(title), matching: find.byType(TaskFace)));
    final sizes = tester.element(find.text('管家')).sizes;
    expect(tester.getSize(row('管家')).height, sizes.rowTall);
    expect(face('管家').width, sizes.avatar);
    for (final title in ['写周报', '续费']) {
      expect(tester.getSize(row(title)).height, sizes.rowMedium);
      expect(face(title).width, sizes.avatarMedium);
      expect(face(title).center.dx, face('管家').center.dx);
      expect(tester.getTopLeft(find.text(title)).dx, tester.getTopLeft(find.text('管家')).dx);
    }
  });

  testWidgets('单行列表按规范的行高，带展开箭头的行不低于 44', (tester) async {
    final desk = await start(tester);
    desk.sessions = [
      session('a', title: '写周报'),
      session('b', title: '发版'),
      session(
        'c',
        title: '查日志',
        more: {
          'delegatedFrom': {'sessionId': 'b', 'delegationId': 'd'},
        },
      ),
    ];
    await launch(tester, [desk]);
    await tester.show(find.text('写周报'));
    double height(String title) =>
        tester.getSize(find.ancestor(of: find.text(title), matching: find.byType(ListRow))).height;
    expect(height('写周报'), tester.element(find.text('写周报')).sizes.row);
    expect(height('写周报'), lessThan(44));
    expect(height('发版'), 44);
    expect(tester.getSize(find.bySemanticsLabel('“发版”的子对话')).height, 44);
  });

  testWidgets('点话题数和右侧小箭头只展开或收起，点 Domo 名字进入对话', (tester) async {
    final desk = await start(tester);
    desk
      ..coordinator = 'lead'
      ..sessions = [
        domo('agent', title: '管家'),
        session('topic', title: '搬家', projectId: 'tmp', more: {'topicOf': 'agent'}),
        domo('alone', title: '发版'),
      ];
    await launch(tester, [desk]);
    await tester.show(find.text('管家'));
    final button = find.bySemanticsLabel('“管家”的子对话');
    final count = find.text('1 个话题');
    final row = find.ancestor(of: count, matching: find.byType(TallRow));
    Finder arrow(LineIconData icon) => find.descendant(of: row, matching: findLine(icon));
    final right = arrow(LineIcons.caretRight);
    expect(tester.getSize(right), const Size.square(12));
    expect(tester.getCenter(right).dy, tester.getCenter(count).dy);
    expect(tester.getTopLeft(right).dx, greaterThan(tester.getTopRight(count).dx));
    expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
    expect(tester.getRect(button).contains(tester.getCenter(count)), isTrue);
    expect(find.bySemanticsLabel('“发版”的子对话'), findsNothing);
    await tester.tapAt(tester.getCenter(count));
    await tester.pump();
    expect(find.text('搬家'), findsOneWidget);
    expect(find.byType(SessionPage), findsNothing);
    await tester.tapAt(tester.getCenter(arrow(LineIcons.caretDown)));
    await tester.pump();
    expect(find.text('搬家'), findsNothing);
    expect(find.byType(SessionPage), findsNothing);
    await tester.tapOn(find.text('管家'));
    expect(find.byType(SessionPage), findsOneWidget);
  });
}
