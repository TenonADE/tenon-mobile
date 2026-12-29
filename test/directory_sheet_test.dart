import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/ui/new_task_page.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'items.dart';

const _home = '/Users/demo';

ListDirectoryResult _listing(String path, List<String> names, {String? parent, Set<String> git = const {}}) =>
    ListDirectoryResult.fromJson({
      'type': 'ListDirectoryResult',
      'path': path,
      'parent': ?parent,
      'directories': [
        for (final name in names) {'name': name, 'path': '$path/$name', 'isGitRepository': git.contains(name)},
      ],
    });

/// [desk] 上的文件夹。“文稿”不让读，“旧资料”已经移走。添加的项目以文件夹名命名，和真实的电脑一样不重复。
void serve(FakeDesk desk) {
  final folders = {
    '/Users': _listing('/Users', ['demo'], parent: '/'),
    _home: _listing(_home, ['Developer', '文稿', '旧资料'], parent: '/Users'),
    '$_home/Developer': _listing('$_home/Developer', ['tenon', 'site'], parent: _home, git: {'tenon'}),
    '$_home/Developer/site': _listing('$_home/Developer/site', [], parent: '$_home/Developer'),
    '$_home/Developer/tenon': _listing('$_home/Developer/tenon', ['docs'], parent: '$_home/Developer'),
  };
  desk
    ..runtimes = [runtime('claude')]
    ..answer = (request) {
      Message reply(CommandResult result) => Response(requestId: request.requestId, result: result);
      Message fail(String code, String message) => Error(
        requestId: request.requestId,
        error: CommandError(code: code, message: message),
      );
      switch (request.command) {
        case ListDirectory(:final path):
          if (folders[path ?? _home] case final listing?) return reply(listing);
          return path!.endsWith('文稿')
              ? fail('PermissionDenied', "EPERM: operation not permitted, scandir '$path'")
              : fail('InvalidArguments', "ENOENT: no such file or directory, lstat '$path'");
        case AddProject(:final path):
          final existing = desk.projects.where((project) => project.path == path).firstOrNull;
          final project = existing ?? Project(id: path, deviceId: 'host', name: path.split('/').last, path: path);
          if (existing == null) desk.projects = [...desk.projects, project];
          return reply(project);
        case CreateSession(:final projectId):
          return reply(session('new', projectId: projectId ?? 'tmp'));
        case SendTurn():
          return reply(turn('t', ExecutionStatus.running));
        case _:
          return null;
      }
    };
}

void main() {
  Future<FakeDesk> start(WidgetTester tester, {String name = '书房的 Mac'}) async {
    final desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start(name: name);
    }))!;
    serve(desk);
    return desk;
  }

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

  final sheet = find.byType(BottomSheet);
  Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text));
  final add = find.widgetWithText(FilledButton, '添加这个文件夹');
  Iterable<C> sent<C extends Command>(FakeDesk desk) => desk.commands.whereType<C>();

  /// 进入 [folder]，等到显示 [path]。
  Future<void> enter(WidgetTester tester, String folder, String path) async {
    await tester.tap(inSheet(folder));
    await tester.show(inSheet(path));
    await tester.pump();
  }

  Future<void> hold(WidgetTester tester, Finder finder) async {
    await tester.longPress(finder);
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('新建对话时没有项目：点提示逐级选文件夹，添加后直接选上，接着就能发', (tester) async {
    final desk = await start(tester);
    desk.projects = [];
    final computers = await launch(tester, [desk]);
    final task = computers.all.single.newTask;
    await tester.tapOn(find.byTooltip('新对话'));
    await tester.waitFor(() => task.runtimes != null);
    await tester.enterText(find.byType(TextField), '写周报');
    await tester.tapOn(find.textContaining('点这里添加'));

    // 从用户目录开始，能去上一级，再进来。
    await tester.show(inSheet(_home));
    expect(sent<ListDirectory>(desk).single.path, isNull);
    await tester.tapOn(find.byTooltip('上一级'));
    await tester.show(inSheet('/Users'));
    await enter(tester, 'demo', _home);
    await enter(tester, 'Developer', '$_home/Developer');
    expect(inSheet('Git 仓库'), findsOneWidget);
    await enter(tester, 'site', '$_home/Developer/site');
    expect(inSheet('里面没有文件夹'), findsOneWidget);

    await tester.tap(add);
    await tester.waitFor(() => sheet.evaluate().isEmpty);
    expect(sent<AddProject>(desk).single.path, '$_home/Developer/site');
    expect(task.project!.name, 'site');
    expect(find.textContaining('还没有项目'), findsNothing);
    await tester.tapOn(find.byTooltip('发送'));
    await tester.waitFor(() => sent<CreateSession>(desk).isNotEmpty && find.byType(SessionPage).evaluate().isNotEmpty);
    expect(sent<CreateSession>(desk).single.projectId, '$_home/Developer/site');
  });

  testWidgets('读不到的文件夹写明原因，留在原处接着选；已经添加过的直接选中，不重复', (tester) async {
    final desk = await start(tester);
    desk.projects = const [
      Project(id: 'a', deviceId: 'host', name: '官网', path: '/site'),
      Project(id: 'p', deviceId: 'host', name: 'tenon', path: '$_home/Developer/tenon'),
    ];
    final computers = await launch(tester, [desk]);
    final computer = computers.all.single;
    await tester.tapOn(find.byTooltip('新对话'));
    expect(computer.newTask.project!.id, 'a');
    await tester.tapOn(find.text('官网').last);
    await tester.tapOn(inSheet('添加项目'));

    await tester.show(inSheet('文稿'));
    await tester.tap(inSheet('文稿'));
    await tester.show(find.textContaining('不允许 Tenon 读取“文稿”'));
    expect(inSheet(_home), findsOneWidget);
    await tester.tap(inSheet('旧资料'));
    await tester.show(find.textContaining('读不到“旧资料”'));
    expect(find.textContaining('“文稿”'), findsNothing);

    await enter(tester, 'Developer', '$_home/Developer');
    expect(find.textContaining('读不到'), findsNothing);
    await enter(tester, 'tenon', '$_home/Developer/tenon');
    await tester.tap(add);
    await tester.waitFor(() => sheet.evaluate().isEmpty);
    expect(computer.newTask.project!.id, 'p');
    expect([for (final project in computer.projects) project.id], ['a', 'p']);
  });

  testWidgets('首页：电脑那一行可以添加，添加后在里面新建；长按项目和电脑新建，都已选好', (tester) async {
    final desk = await start(tester);
    final other = await start(tester, name: '客厅的 Mac');
    other.projects = const [
      Project(id: 'x', deviceId: 'host', name: '照片', path: '/photos'),
      Project(id: 'y', deviceId: 'host', name: '账本', path: '/books'),
    ];
    final computers = await launch(tester, [desk, other]);
    final [first, second] = computers.all;
    // 还没有对话时也在。
    await tester.tapOn(find.byTooltip('在 书房的 Mac 上添加项目'));
    await tester.show(inSheet('在 书房的 Mac 上添加项目'));
    await tester.show(inSheet(_home));
    await enter(tester, 'Developer', '$_home/Developer');
    await tester.tap(add);
    await tester.waitFor(() => find.byType(NewTaskPage).evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(first.newTask.project!.name, 'Developer');
    await tester.tapOn(find.byTooltip('返回'));

    await hold(tester, find.text('账本'));
    await tester.tapOn(find.text('在这个项目里新建对话'));
    expect(find.descendant(of: find.byType(NewTaskPage), matching: find.text('客厅的 Mac')), findsOneWidget);
    expect(second.newTask.project!.id, 'y');
    await tester.tapOn(find.byTooltip('返回'));

    await hold(tester, find.text('客厅的 Mac'));
    await tester.tapOn(find.text('在这台电脑上新建对话'));
    expect(find.descendant(of: find.byType(NewTaskPage), matching: find.text('客厅的 Mac')), findsOneWidget);
  });

  testWidgets('上一个对话还没建完时从别的项目新建，先等它，不换掉它的项目', (tester) async {
    final desk = await start(tester);
    desk.projects = const [
      Project(id: 'x', deviceId: 'host', name: '照片', path: '/photos'),
      Project(id: 'y', deviceId: 'host', name: '账本', path: '/books'),
    ];
    desk.answer = (request) => request.command is CreateSession ? const Pong() : null;
    final computers = await launch(tester, [desk]);
    final task = computers.all.single.newTask;
    await hold(tester, find.text('照片'));
    await tester.tapOn(find.text('在这个项目里新建对话'));
    await tester.waitFor(() => task.runtimes != null);
    await tester.enterText(find.byType(TextField), '整理照片');
    await tester.pump();
    await tester.tapOn(find.byTooltip('发送'));
    expect(task.starting, isNotNull);
    await tester.tapOn(find.byTooltip('返回'));

    await hold(tester, find.text('账本'));
    await tester.tapOn(find.text('在这个项目里新建对话'));
    expect(task.project!.id, 'x');
  });

  testWidgets('基础中继、旧版和离线时写明原因，不能浏览；换到能用的途径后自动接着', (tester) async {
    final desk = await start(tester);
    desk
      ..projects = []
      ..relayTier = RelayTier.ordinary;
    final old = await start(tester, name: '旧 Mac');
    old.projectDirectories = false;
    await launch(tester, [desk, old]);

    await tester.tapOn(find.byTooltip('在 旧 Mac 上添加项目'));
    expect(find.textContaining('旧 Mac 上的 Tenon 版本太旧'), findsOneWidget);
    expect(add, findsNothing);
    await tester.tapOn(find.text('取消'));

    await tester.tapOn(find.byTooltip('新对话'));
    expect(find.textContaining('还没有项目，可以先选“无项目”。现在走基础中继'), findsOneWidget);
    await tester.tapOn(find.text('选择项目'));
    expect(find.descendant(of: sheet, matching: find.textContaining('现在走基础中继')), findsOneWidget);
    // 点了不收起，也不打开浏览。
    await tester.tapOn(inSheet('添加项目'));
    expect(inSheet('无项目'), findsOneWidget);
    await tester.tapOn(inSheet('无项目'));
    await tester.tapOn(find.byTooltip('返回'));

    await tester.tapOn(find.byTooltip('在 书房的 Mac 上添加项目'));
    expect(find.descendant(of: sheet, matching: find.textContaining('现在走基础中继')), findsOneWidget);
    expect(sent<ListDirectory>(desk), isEmpty);
    desk.relayTier = null;
    final restore = desk.cut();
    await tester.show(find.descendant(of: sheet, matching: find.textContaining('没连上 书房的 Mac')));
    restore();
    await tester.show(inSheet(_home));
    expect(tester.widget<FilledButton>(add).onPressed, isNotNull);
  });

  testWidgets('小屏、横屏、大字号和英文都不溢出，按钮点得到', (tester) async {
    final desk = await start(tester, name: 'A very long computer name in the study');
    await launch(tester, [desk]);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.tapOn(find.byTooltip('在 A very long computer name in the study 上添加项目'));
    await tester.show(inSheet('文稿'));
    await tester.tap(inSheet('文稿'));
    await tester.show(find.textContaining('不允许 Tenon 读取'));
    for (final size in const [Size(320, 568), Size(844, 390), Size(1180, 820)]) {
      for (final (scale, language) in [(1.0, 'zh'), (2.0, 'zh'), (2.0, 'en')]) {
        final reason = '$size $scale $language';
        tester.view.physicalSize = size * 3;
        tester.platformDispatcher
          ..localesTestValue = [Locale(language)]
          ..textScaleFactorTestValue = scale;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: reason);
        expect(find.byType(FilledButton).hitTestable(), findsOneWidget, reason: reason);
        expect(
          find.byTooltip(language == 'en' ? 'Parent folder' : '上一级').hitTestable(),
          findsOneWidget,
          reason: reason,
        );
      }
    }
  });
}
