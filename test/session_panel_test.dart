import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/session_panel.dart';
import 'package:tenon_mobile/ui/git_page.dart';
import 'package:tenon_mobile/ui/terminal_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_link.dart';

PluginInfo _plugin(String id, {bool builtin = true, bool enabled = true, String version = '0.1.0'}) => PluginInfo(
  builtin: builtin,
  enabled: enabled,
  status: enabled ? PluginInfoStatus.idle : PluginInfoStatus.disabled,
  manifest: PluginManifest(
    id: id,
    name: id,
    version: version,
    api: 1,
    entry: 'main.js',
    contributes: PluginContributions(
      panels: [
        PluginPanel(
          id: id,
          title: id,
          icon: PluginIcon.terminal,
          kind: PluginPanelKind.web,
          requires: PluginPanelRequires.project,
          entry: 'ui/index.html',
        ),
      ],
    ),
  ),
);

const _start = {'type': 'start', 'cols': 40, 'rows': 20};
const _input = {'type': 'input', 'data': 'hello\r'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('面板通道', () {
    late FakeLink link;
    late DaemonClient client;
    late SessionPanel panel;
    final problems = <PanelProblem?>[];
    final posts = <Map<String, Object?>>[];
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));
    Iterable<C> sent<C extends Command>() =>
        link.sent.whereType<Request>().map((request) => request.command).whereType<C>();

    Future<void> connect(
      String id, {
      PluginInfo? plugin,
      bool Function(Map<String, Object?>)? accepts,
      RelayTier? tier,
    }) async {
      link = FakeLink();
      problems.clear();
      posts.clear();
      client.start();
      await settle();
      link.receive(
        Welcome(
          versions: protocolVersions,
          version: 4,
          relayTier: tier,
          features: const PeerFeatures(plugins: true, pluginPanels: true),
        ),
      );
      await settle();
      if (tier != null) return;
      panel = SessionPanel(
        client.panels!,
        OpenPluginPanel(
          pluginId: id,
          viewId: id,
          sessionId: 's',
          locale: OpenPluginPanelLocale.zh,
          state: id == 'requests' ? const {'basic': true} : null,
        ),
        accepts ?? terminalAllowed,
        problems.add,
        posts.add,
      )..start().ignore();
      link.reply<ListPlugins>(PluginList(plugins: [plugin ?? _plugin(id)]));
      await settle();
    }

    Future<void> opened({String stream = 'one', String session = 's', String? cwd = '/tree'}) async {
      link.reply<OpenPluginPanel>(
        PluginPanelOpened(
          streamId: stream,
          context: PluginContext(sessionId: session, cwd: cwd),
        ),
      );
      await settle();
    }

    setUp(() {
      client = DaemonClient(
        dial: directOnly(() async => link),
        onStatus: (_, _) {},
        onListChanged: (_) {},
        onActivities: (_) {},
        onRoutes: (_) {},
      );
    });
    tearDown(() => client.close());

    test('网页准备好才发，只转发该面板允许的内容，不能带上会话和通道', () async {
      await connect('terminal');
      await opened();
      expect(problems, [null]);
      Map<String, Object?> message(int id, Object payload) => {'type': 'send', 'id': id, 'payload': payload};

      await panel.receive(message(1, _start));
      expect(sent<PluginPanelMessage>(), isEmpty);
      await panel.receive({'type': 'ready'});
      for (final bad in [
        {...message(2, _input), 'sessionId': 'other'},
        {...message(2, _input), 'streamId': 'other'},
        message(2, {..._input, 'streamId': 'other'}),
        message(2, {'type': 'SendTurn', 'sessionId': 'other'}),
        message(2, {'type': 'OpenPluginPanel', 'pluginId': 'files'}),
      ]) {
        await panel.receive(bad);
        expect(posts.last, {'type': 'sent', 'id': 2, 'error': 'Unavailable'});
      }
      expect(sent<PluginPanelMessage>(), isEmpty);

      panel.receive(message(3, _input)).ignore();
      final command = sent<PluginPanelMessage>().single;
      expect(command.streamId, 'one');
      expect(command.payload, _input);
      link.reply<PluginPanelMessage>(const Ok());
      await settle();
      expect(posts.last, {'type': 'sent', 'id': 3});
    });

    test('电脑给的不是这个对话，或终端没有工作目录时不接通', () async {
      await connect('git', accepts: (_) => true);
      await opened(session: 'other');
      expect(problems, [PanelProblem.failed]);
      await panel.receive({'type': 'ready'});
      await panel.receive({'type': 'send', 'id': 1, 'payload': _input});
      expect(sent<PluginPanelMessage>(), isEmpty);
      expect(sent<ClosePluginPanel>().single.streamId, 'one');

      client.close();
      await connect('terminal');
      await opened(cwd: null);
      expect(problems, [PanelProblem.failed]);
    });

    test('断线换了通道后，不收旧通道的输出，也不补发旧操作', () async {
      await connect('terminal');
      await opened();
      await panel.receive({'type': 'ready'});
      panel.receive({'type': 'send', 'id': 1, 'payload': _input}).ignore();
      expect(sent<PluginPanelMessage>(), hasLength(1));
      panel.dispose();
      client.close();
      await connect('terminal');
      await opened(stream: 'two');
      await panel.receive({'type': 'ready'});
      for (final stream in ['one', 'two']) {
        link.receive(PluginPanelData(streamId: stream, payload: {'data': stream}));
      }
      await settle();
      expect(
        [for (final post in posts) post['payload']],
        [
          {'data': 'two'},
        ],
      );
      expect(sent<PluginPanelMessage>(), isEmpty);
    });

    test('离开终端只断开显示，明确关闭才结束；其他面板离开就关掉', () async {
      await connect('terminal');
      await opened();
      panel.dispose();
      expect(sent<ClosePluginPanel>(), isEmpty);
      expect(sent<Unsubscribe>().single.streamId, 'one');

      client.close();
      await connect('terminal');
      await opened();
      panel
        ..closeTerminal()
        ..dispose();
      expect(sent<ClosePluginPanel>().single.streamId, 'one');
      expect(sent<Unsubscribe>(), isEmpty);

      client.close();
      await connect('git');
      panel.dispose();
      // 离开后才打开完成。
      await opened();
      expect(sent<ClosePluginPanel>().single.streamId, 'one');
    });

    test('旧请求插件会发送命令和回复，开始订阅前就阻止打开', () async {
      await connect('requests');
      expect(sent<OpenPluginPanel>(), isEmpty);
      expect(problems, [PanelProblem.outdated]);
      panel.dispose();
      client.close();
      await connect('requests', plugin: _plugin('requests', version: '0.2.0'));
      expect(sent<OpenPluginPanel>().single.state, {'basic': true});
      await opened();
      expect(problems, [null]);
    });

    test('不是内置的、关掉的插件和基础中继都不打开', () async {
      await connect('git', plugin: _plugin('git', builtin: false));
      expect(problems, [PanelProblem.outdated]);
      client.close();
      await connect('git', plugin: _plugin('git', enabled: false));
      expect(problems, [PanelProblem.disabled]);
      expect(sent<OpenPluginPanel>(), isEmpty);
      client.close();
      await connect('git', tier: RelayTier.ordinary);
      expect(panelProblem(ConnectionStatus.open, client, remote: false), PanelProblem.ordinary);
      expect(panelProblem(ConnectionStatus.reconnecting, client, remote: false), PanelProblem.offline);
    });
  });

  group('终端', () {
    const first = '76543210-0000-4000-a000-123456789abc';
    const second = '76543210-0000-4000-a000-123456789def';
    Map<String, Object?> state(String id, {Object? exit}) => {
      'type': 'state',
      'terminalId': id,
      'title': 'shell',
      'busy': false,
      'exit': ?exit,
    };

    test('接通后才收输入，只启动一次，退出后只能重新启动', () async {
      useRealNetwork();
      final desk = await FakeDesk.start();
      final computers = await pairAll([desk]);
      final tabs = TerminalTabs(computers, computers.all.single, 's');
      expect(tabs.accepts(_input), isFalse);
      expect(tabs.update(state(first)), isFalse);
      expect(tabs.accepts(_start), isTrue);
      expect(tabs.accepts(_start), isFalse);
      expect(tabs.accepts(_input), isFalse);
      expect(tabs.update(state('伪造')), isFalse);
      expect(tabs.update(state(first)), isTrue);
      expect(tabs.accepts(_input), isTrue);
      expect(tabs.accepts({..._start, 'type': 'restart'}), isFalse);
      tabs.update(state(first, exit: 0));
      expect(tabs.accepts(_input), isFalse);
      expect(tabs.accepts({..._start, 'type': 'restart'}), isTrue);

      // 断线后要重新接上才收输入，标识仍是电脑发来的那个。
      tabs.disconnected();
      expect(tabs.accepts(_input), isFalse);
      expect(tabs.state, {'terminalId': first});
    });

    test('标识按电脑和对话保存，重启后接回；磁盘上的坏标识不用', () async {
      useRealNetwork();
      final desk = await FakeDesk.start();
      final computers = await pairAll([desk]);
      final computer = computers.all.single;
      TerminalTabs(computers, computer, 's')
        ..accepts(_start)
        ..update(state(first));
      await settle();
      final again = await Computers.load();
      addTearDown(again.dispose);
      expect(TerminalTabs(again, again.all.single, 's').state, {'terminalId': first});
      expect(TerminalTabs(again, again.all.single, 'other').state, isNull);
      computers.saveTerminals(computer, 'bad', ['../x', second], 0);
      expect(TerminalTabs(computers, computer, 'bad').state, {'terminalId': second});
    });

    test('只打开完整的 HTTP(S) 网址', () {
      for (final url in ['https://example.org/path', 'http://example.org/']) {
        expect(terminalUrl(url), Uri.parse(url));
      }
      for (final url in [
        'tenon://session/s',
        'file:///a',
        'javascript:alert(1)',
        'http:foo',
        'https://a@b',
        'http://x\ny',
        'https://x/\u0000',
        r'http://x/\',
        "https://x/${'a' * 8192}",
      ]) {
        expect(terminalUrl(url), isNull, reason: url);
      }
    });
  });

  group('Git 草稿', () {
    const drafts = {'.': '保留文字', 'plugins/git': '另一个仓库'};
    const state = {
      'repo': '.',
      'tab': 'changes',
      'open': ['unstaged:src/main.ts'],
      'drafts': drafts,
    };

    test('网页保存的状态里不能夹带操作和越界路径', () {
      expect(gitStateAllowed(state), isTrue);
      expect(gitStateAllowed({...state, 'tab': 'worktrees'}), isTrue);
      for (final bad in [
        null,
        {...state, 'repo': '..'},
        {
          ...state,
          'open': ['staged:../bad'],
        },
        {...state, 'op': 'push'},
        {
          ...state,
          'drafts': {'.': '中' * 6000},
        },
        {
          ...state,
          'drafts': {'../bad': 'x'},
        },
      ]) {
        expect(gitStateAllowed(bad), isFalse, reason: '$bad');
      }
    });

    test('提交说明重启后还在，清空就删掉', () async {
      useRealNetwork();
      final desk = await FakeDesk.start()
        ..sessions = [session('s')];
      final computers = await pairAll([desk]);
      final computer = computers.all.single..saveGitDrafts('s', '.', drafts);
      computers.pause();
      await settle();
      final again = await Computers.load();
      addTearDown(again.dispose);
      expect(again.all.single.gitDrafts('s'), {'repo': '.', 'drafts': drafts});
      computer.saveGitDrafts('s', '.', const {});
      expect(computer.gitDrafts('s'), isNull);
    });
  });
}
