import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/ui/changes_card.dart';
import 'package:tenon_mobile/ui/found_mark.dart';
import 'package:tenon_mobile/ui/git_page.dart';
import 'package:tenon_mobile/ui/overview_sheet.dart';
import 'package:tenon_mobile/ui/session_panel_page.dart';
import 'package:tenon_mobile/ui/step_rows.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'fake_desk.dart';
import 'fake_webview.dart';
import 'items.dart';

const _manifest = PluginManifest(
  id: 'git',
  name: 'Git',
  version: '0.1.0',
  api: 1,
  entry: 'main.js',
  contributes: PluginContributions(
    openers: [
      PluginOpener(accepts: [PluginOpenerAcceptsItem.diff], panel: 'git'),
    ],
    panels: [
      PluginPanel(
        id: 'git',
        title: 'Git',
        icon: PluginIcon.gitBranch,
        kind: PluginPanelKind.web,
        requires: PluginPanelRequires.project,
        entry: 'ui/index.html',
      ),
    ],
  ),
);

const _path = '/tenon/src/main.ts';

class _Browser extends UrlLauncherPlatform {
  final opened = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    expect(options.mode, PreferredLaunchMode.externalApplication);
    opened.add(url);
    return true;
  }
}

const _target = PluginDiffLink(path: _path);
const _state = {
  'repo': '.',
  'tab': 'changes',
  'open': ['unstaged:src/main.ts'],
  'drafts': {'.': '保留文字', 'plugins/git': '另一个仓库'},
};
const _repo = {'repo': '.'};
final _hash = 'a' * 40;
final _plan = {
  'source': 'main',
  'head': _hash,
  'remote': 'origin',
  'branch': 'main',
  'isDefault': true,
  'setUpstream': false,
};
final _commit = {..._repo, 'message': '保留文字', 'version': 'b' * 64};
final _push = {..._repo, 'plan': _plan, 'confirmed': true};

Map<String, Object?> payload(String method, Object? params) => {'id': 1, 'method': method, 'params': params};

void main() {
  test('Git 页只执行匹配哈希的脚本，禁止联网和表单提交', () {
    final html = File('assets/git.html').readAsStringSync();
    final script = RegExp('<script type="module">(.*?)</script>', dotAll: true).allMatches(html).single[1]!;
    expect(html, contains("script-src 'sha256-${base64.encode(sha256.convert(utf8.encode(script)).bytes)}';"));
    for (final name in ['default-src', 'connect-src', 'base-uri', 'form-action']) {
      expect(html, contains("$name 'none'"));
    }
  });

  test('Git 请求逐项校验，操作名、通道、会话和额外字段不能混入', () {
    for (final (method, params) in <(String, Map<String, Object?>)>[
      ('start', {}),
      ('start', _repo),
      ('select', {'repo': 'plugins/git'}),
      ('refresh', {}),
      ('scan', {}),
      ('visible', {'visible': false}),
      ('locate', {'path': _path}),
      ('diff', {..._repo, 'group': 'staged', 'path': 'a.ts'}),
      ('diff', {..._repo, 'commit': _hash, 'path': 'b', 'from': 'a'}),
      (
        'stage',
        {
          ..._repo,
          'paths': ['src/a.ts'],
        },
      ),
      (
        'unstage',
        {
          ..._repo,
          'paths': ['src/a.ts'],
        },
      ),
      ('discard', {..._repo, 'group': 'untracked', 'path': 'a', 'stamp': ':1:2:3'}),
      ('commit', _commit),
      ('push', _push),
      ('pull', {..._repo, 'branch': 'main'}),
      ('fetch', _repo),
      ('switch', {..._repo, 'remote': 'origin', 'branch': 'topic/a'}),
      ('create', {..._repo, 'branch': 'fix/a'}),
      ('cancel', {..._repo, 'op': 1}),
      ('dismiss', {..._repo, 'op': 1}),
      ('log', {..._repo, 'skip': 0}),
      ('commitDetail', {..._repo, 'hash': _hash}),
      ('branches', _repo),
    ]) {
      expect(gitAllowed(payload(method, params), _target), isTrue, reason: method);
      expect(gitAllowed({...payload(method, params), 'sessionId': 's'}, _target), isFalse);
      expect(gitAllowed(payload(method, {...params, 'streamId': 'other'}), _target), isFalse);
    }
    for (final bad in [
      payload('OpenPluginPanel', _repo),
      payload('push', {..._push, 'confirmed': false}),
      payload('push', {
        ..._push,
        'plan': {..._plan, 'force': true},
      }),
      payload('push', {
        ..._push,
        'plan': {..._plan, 'head': 'HEAD'},
      }),
      payload('create', {..._repo, 'branch': '--force'}),
      payload('switch', {..._repo, 'branch': 'a', 'remote': false}),
      payload('commit', {..._commit, 'message': false}),
      payload('commit', {..._commit, 'version': 'HEAD'}),
      payload('log', {..._repo, 'skip': -1}),
      payload('cancel', {..._repo, 'op': 0}),
      payload('discard', {..._repo, 'group': 'staged', 'path': 'a', 'stamp': 'stamp'}),
      payload('diff', {..._repo, 'commit': _hash, 'path': 'a', 'from': '../b'}),
      payload('locate', {'path': 'other'}),
      payload('fetch', {'repo': '..'}),
      for (final path in ['/etc/passwd', '../x', 'x/../y', r'..\x', 'C:/x', 'a\x00b', '', null])
        payload('stage', {
          ..._repo,
          'paths': ['a', path],
        }),
    ]) {
      expect(gitAllowed(bad, _target), isFalse, reason: '$bad');
    }
    expect(gitAllowed(payload('locate', {'path': _path}), null), isFalse);
  });

  late FakeWebView web;
  late FakeDesk desk;
  const plugin = PluginInfo(builtin: true, enabled: true, status: PluginInfoStatus.idle, manifest: _manifest);
  Future<void> chat(
    WidgetTester tester, {
    String? problem,
    bool split = false,
    String path = _path,
    String project = 'p',
    bool repository = true,
  }) async {
    tester.usePhone();
    tester.view
      ..physicalSize = split ? const Size(900, 600) : const Size(320, 740)
      ..devicePixelRatio = 1;
    addTearDown(() => rootBundle.evict('assets/git.html'));
    web = FakeWebView();
    WebViewPlatform.instance = web;
    desk = (await tester.runAsync(() {
      useRealNetwork();
      return FakeDesk.start();
    }))!;
    desk
      ..pluginPanels = problem != 'old'
      ..projects = [
        for (final project in desk.projects)
          Project.fromJson({
            ...project.toJson(),
            if (repository && project.id == 'p') 'repository': {'id': 'r', 'root': '/tenon', 'worktree': false},
          }),
      ]
      ..sessions = [session('s', title: '主对话', projectId: project, more: {})]
      ..runtimes = [runtime('r')]
      ..entities['s'] = [turn('t', ExecutionStatus.completed)]
      ..items['s'] = [
        ToolItem(
          id: 'edit',
          turnId: 't',
          status: ItemStatus.completed,
          kind: ToolKind.edit,
          title: 'edit',
          locations: [],
          content: [
            DiffContent(
              path: path,
              oldText: 'a',
              newText: 'b',
              hunks: [],
              additions: 1,
              deletions: 1,
              truncated: false,
            ),
          ],
          rawInput: null,
        ),
        agent('reply', '处理好了', status: ItemStatus.completed),
      ];
    var streams = 0;
    desk.answer = (request) {
      final result = switch (request.command) {
        ListPlugins() => const PluginList(plugins: [plugin]),
        OpenPluginPanel() => PluginPanelOpened(
          streamId: 'git-${++streams}',
          context: PluginContext(sessionId: problem == 'mismatch' ? 'other' : 's'),
        ),
        PluginPanelMessage() || ClosePluginPanel() => const Ok(),
        _ => null,
      };
      return result == null ? null : Response(requestId: request.requestId, result: result);
    };
    final computers = await tester.openChat([desk], find.byType(ChangesCard));
    await tester.waitFor(() => hasGitPanel(computers.all.single) && computers.all.single.projects.isNotEmpty);
    await tester.pump();
  }

  Future<void> menu(WidgetTester tester) async {
    await tester.tapOn(find.byTooltip('更多'));
    await tester.tapOn(find.text('Git'));
  }

  Future<Map<String, Object?>> init(WidgetTester tester) async {
    await tester.show(find.byType(WebViewWidget));
    web.send({'type': 'loaded'});
    web.send({'type': 'ready'});
    await tester.pump();
    return web.posts.lastWhere((post) => post['type'] == 'init');
  }

  Future<void> expand(WidgetTester tester) =>
      tester.tapOn(find.descendant(of: find.byType(ChangesCard), matching: find.byType(FoldRow)));

  testWidgets('菜单在平板右栏打开，网页不能改插件、会话和通道，外链只交给系统浏览器', (tester) async {
    await chat(tester, split: true);
    await menu(tester);
    expect((await init(tester))['target'], isNull);
    expect(tester.getTopLeft(find.byType(SessionPanelPage)).dx, 320);
    final command = desk.commands.whereType<OpenPluginPanel>().single;
    expect([command.pluginId, command.viewId, command.sessionId], ['git', 'git', 's']);
    final browser = _Browser();
    UrlLauncherPlatform.instance = browser;
    for (final link in [
      for (final url in [
        'javascript:alert(1)',
        'file:///bad',
        'https://u@evil.org',
        'https://',
        'https://example.org/1',
        'http://example.org/2',
      ])
        {'type': 'url', 'url': url},
      {'type': 'url', 'url': 'https://example.org/3', 'pluginId': 'files'},
      {'type': 'session', 'sessionId': 'other'},
    ]) {
      web.send({'type': 'open', 'link': link});
    }
    expect(browser.opened, ['https://example.org/1', 'http://example.org/2']);
    for (final value in [
      {'id': 1, 'payload': payload('exec', {})},
      {
        'id': 2,
        'payload': payload('locate', {'path': _path}),
      },
      {'id': 3, 'channel': 7, 'payload': payload('start', {})},
      {'id': 4, 'payload': payload('start', {})},
    ]) {
      web.send({'type': 'send', ...value});
    }
    await tester.waitFor(() => web.posts.any((p) => p['type'] == 'sent' && p['id'] == 4));
    expect(desk.commands.whereType<PluginPanelMessage>().single.streamId, 'git-1');
  });

  testWidgets('平板右栏从概览定位 Git 文件', (tester) async {
    await chat(tester, split: true);
    await tester.tapOn(find.byTooltip('更多'));
    expect(tester.getTopLeft(find.text('概览')).dy, lessThan(tester.getTopLeft(find.text('Git')).dy));
    await tester.tapOn(find.text('概览'));
    final sheet = find.byType(OverviewSheet);
    expect(tester.getTopLeft(sheet).dx, greaterThanOrEqualTo(320));
    await tester.tapOn(find.descendant(of: sheet, matching: find.text('src/main.ts')));
    expect((await init(tester))['target'], _target.toJson());
    expect(tester.getTopLeft(find.byType(SessionPanelPage)).dx, 320);
  });

  for (final (reason, problem, repository) in [('连接不支持面板', 'old', true), ('项目不是 Git 仓库', null, false)]) {
    testWidgets('$reason时，概览回到改动步骤', (tester) async {
      await chat(tester, problem: problem, repository: repository);
      await tester.tapOn(find.byTooltip('更多'));
      await tester.tapOn(find.text('概览'));
      await tester.tapOn(find.descendant(of: find.byType(OverviewSheet), matching: find.text('src/main.ts')));
      await tester.pump();
      expect(find.byType(FoundMark).hitTestable(), findsOneWidget);
      expect(desk.commands.whereType<OpenPluginPanel>(), isEmpty);
    });
  }

  testWidgets('展开汇总后保留文件箭头，定位 Git，系统和顶栏返回均先交给网页', (tester) async {
    await chat(tester);
    await expand(tester);
    expect(find.descendant(of: find.byType(ChangesCard), matching: find.byTooltip('在文件面板打开')), findsOneWidget);
    await tester.tapOn(find.text('在 Git 中查看'));
    expect((await init(tester))['target'], _target.toJson());
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(web.posts.last['type'], 'back');
    expect(find.byType(SessionPanelPage), findsOneWidget);
    await tester.tapOn(find.byTooltip('返回').last);
    expect(web.posts.where((p) => p['type'] == 'back'), hasLength(2));
    web.send({'type': 'close'});
    await tester.pumpAndSettle();
    expect(find.byType(DiffView), findsOneWidget);
  });

  for (final (project, path) in [('p', '/tenon-tasks/feat/src/main.ts'), ('tmp', 'src/main.ts')]) {
    testWidgets('并排工作树或无仓库的私有目录不显示定位入口 $project', (tester) async {
      await chat(tester, project: project, path: path);
      await expand(tester);
      expect(find.text('在 Git 中查看'), findsNothing);
    });
  }

  for (final (method, params) in [('commit', _commit), ('push', _push)]) {
    testWidgets('$method 换通道后不重发，状态中不能夹带写操作，关页保留草稿', (tester) async {
      await chat(tester);
      await menu(tester);
      await init(tester);
      for (final state in [
        _state,
        {..._state, 'repo': '..'},
        {
          ..._state,
          'open': ['staged:../bad'],
        },
        {..._state, 'op': method},
        {
          ..._state,
          'drafts': {'.': '中' * 6000},
        },
        {
          ..._state,
          'drafts': {'../bad': 'x'},
        },
      ]) {
        web.send({
          'type': 'update',
          'change': {'state': state},
        });
      }
      for (final phase in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(phase);
      }
      await tester.pump();
      expect(desk.commands.whereType<OpenPluginPanel>(), hasLength(1));
      web.send({'type': 'send', 'id': 1, 'payload': payload(method, params)});
      await tester.waitFor(() => desk.commands.whereType<PluginPanelMessage>().isNotEmpty);
      final restore = desk.cut();
      await tester.show(find.textContaining('电脑已离线'));
      restore();
      expect((await init(tester))['state'], _state);
      await tester.waitFor(() => desk.credited.contains('git-2'));
      for (final stream in ['git-1', 'git-2']) {
        desk.send(PluginPanelData(streamId: stream, payload: {'data': stream, 'last': true}));
      }
      await tester.waitFor(() => web.posts.any((p) => p['type'] == 'message'));
      expect(web.posts.where((p) => p['type'] == 'message').single['payload'], {'data': 'git-2', 'last': true});
      expect(desk.commands.whereType<PluginPanelMessage>().single.streamId, 'git-1');
      web.send({'type': 'close'});
      await tester.pumpAndSettle();
      await menu(tester);
      final draft = {'repo': '.', 'drafts': _state['drafts']};
      expect((await init(tester))['state'], draft);
      expect(await tester.savedDrafts(), {
        's': {'git': draft},
      });
      web.send({
        'type': 'update',
        'change': {
          'state': {..._state, 'drafts': <String, String>{}},
        },
      });
      expect(await tester.savedDrafts(), isEmpty);
    });
  }

  testWidgets('插件停用后从菜单和改动汇总一起移除', (tester) async {
    await chat(tester);
    await expand(tester);
    await tester.show(find.text('在 Git 中查看'));
    desk.send(PluginUpdated(pluginId: 'git', plugin: PluginInfo.fromJson({...plugin.toJson(), 'enabled': false})));
    await tester.waitFor(() => find.text('在 Git 中查看').evaluate().isEmpty);
    await tester.tapOn(find.byTooltip('更多'));
    expect(find.text('文件'), findsOneWidget);
    expect(find.text('Git'), findsNothing);
  });

  for (final (problem, reason) in [('old', '版本太旧'), ('mismatch', '打不开面板'), ('ordinary', '基础中继'), ('disabled', '关掉了')]) {
    testWidgets('打不开时说明原因 $problem', (tester) async {
      await chat(tester, problem: problem);
      await menu(tester);
      if (problem == 'disabled') {
        await init(tester);
        desk.send(PluginUpdated(pluginId: 'git', plugin: PluginInfo.fromJson({...plugin.toJson(), 'enabled': false})));
      }
      if (problem == 'ordinary') {
        await init(tester);
        final restore = desk.cut();
        await tester.show(find.textContaining('电脑已离线'));
        desk.relayTier = RelayTier.ordinary;
        restore();
      }
      await tester.show(find.textContaining(reason));
    });
  }
}
