import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/connection/daemon_client.dart';
import 'package:tenon_mobile/state/artifact_files.dart';
import 'package:tenon_mobile/state/message_input.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_host.dart';

PluginInfo plugin(String id, {bool enabled = false, bool builtin = true, bool coordinator = false}) => PluginInfo(
  builtin: builtin,
  enabled: enabled,
  autoBind: coordinator ? null : enabled,
  status: enabled ? PluginInfoStatus.running : PluginInfoStatus.disabled,
  manifest: PluginManifest(
    id: id,
    name: id,
    version: '1.0.0',
    api: 1,
    entry: 'main.js',
    contributes: PluginContributions(coordinator: coordinator ? true : null),
  ),
);

ArtifactSummary artifact(int version) => ArtifactSummary(
  id: 'a',
  title: '首页',
  kind: ArtifactKind.html,
  latestVersion: version,
  entry: 'index.html',
  fileCount: 1,
  totalBytes: 100,
  sessions: const [],
  sourceSessionId: 'old',
  projectId: 'other',
  createdAt: 100,
  updatedAt: 100 * version,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDesk desk;
  setUp(() async {
    useRealNetwork();
    desk = await FakeDesk.start();
    desk
      ..runtimes = [runtime('r')]
      ..settings = const PeerFeatures(unifiedWorkbench: true, artifactFiles: true, builtinPlugins: true)
      ..answer = (request) {
        final result = switch (request.command) {
          ListPlugins() => PluginList(
            plugins: [
              plugin('memory'),
              plugin('workbench'),
              plugin('third', builtin: false),
              plugin('super-agent', enabled: true, coordinator: true),
            ],
          ),
          SetPluginEnabled(:final pluginId, :final enabled) => plugin(pluginId, enabled: enabled),
          ListTodos() => const TodoList(todos: []),
          ListArtifacts() => ArtifactList(artifacts: [artifact(1)]),
          OpenTopic() => session('topic'),
          DeleteArtifact() => const Ok(),
          _ => null,
        };
        return result == null ? null : Response(requestId: request.requestId, result: result);
      };
  });

  test('电脑只提供内置插件全局开关，回复、推送和删除同步到本机列表', () async {
    final computer = (await pairAll([desk])).all.single;
    await until(() => computer.plugins.isNotEmpty);
    expect(computer.builtinPlugins.map((p) => p.manifest.id), ['memory', 'workbench']);
    expect(computer.workbenchEnabled, isFalse);
    expect(desk.commands.whereType<ListArtifacts>(), isEmpty);
    await computer.setBuiltinEnabled(computer.plugin('memory')!, true);
    await computer.setBuiltinEnabled(computer.plugin('workbench')!, true);
    expect(desk.commands.whereType<SetPluginEnabled>().map((c) => (c.pluginId, c.enabled, c.autoBind)), [
      ('memory', true, true),
      ('workbench', true, true),
    ]);
    expect(computer.workbenchEnabled, isTrue);
    await until(() => computer.artifacts.isNotEmpty);
    desk.send(ArtifactUpdated(artifactId: 'a', artifact: artifact(2)));
    await until(() => computer.artifacts.values.single.latestVersion == 2);
    await deleteArtifact(computer.client, 'a');
    desk.send(const ArtifactUpdated(artifactId: 'a'));
    await until(() => computer.artifacts.isEmpty);
    desk.send(ArtifactUpdated(artifactId: 'a', artifact: artifact(3)));
    await until(() => computer.artifacts.isNotEmpty);
    desk.send(PluginUpdated(pluginId: 'workbench', plugin: plugin('workbench')));
    await until(() => !computer.workbenchEnabled);
    expect(computer.artifacts, isEmpty);
    expect(computer.snapshotProblem, ArtifactProblem.disabled);
  });

  test('列表请求还在路上时的更新和删除优先于旧回复', () async {
    final computer = (await pairAll([desk])).all.single;
    await until(() => computer.plugins.isNotEmpty);
    await computer.setBuiltinEnabled(computer.plugin('workbench')!, true);
    await until(() => computer.artifacts.isNotEmpty);
    final answer = desk.answer!;
    for (final next in [artifact(2), null]) {
      desk.answer = (request) {
        if (request.command is ListArtifacts) {
          desk.send(ArtifactUpdated(artifactId: 'a', artifact: next));
        }
        return answer(request);
      };
      await computer.refreshArtifacts();
      expect(computer.artifacts.values.firstOrNull?.latestVersion, next?.latestVersion);
    }
  });

  test('产物可跨项目随话题首条消息走可恢复发件箱发送', () async {
    final computer = (await pairAll([desk])).all.single;
    await until(() => computer.plugins.isNotEmpty);
    await computer.setBuiltinEnabled(computer.plugin('workbench')!, true);
    final task = computer.newTopic(domo('main'));
    await task.load();
    task.text
      ..mentions = const [SessionMention.artifact('a', '首页')]
      ..text = '参考 @首页';
    expect(task.ready, isTrue);
    await computer.setBuiltinEnabled(computer.plugin('workbench')!, false);
    expect(task.ready, isFalse);
    expect(task.text.hasArtifacts, isTrue);
    await computer.setBuiltinEnabled(computer.plugin('workbench')!, true);
    expect((await task.start())?.id, 'topic');
    expect(desk.commands.whereType<OpenTopic>().single.message, isNull);
    await until(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    final sent = desk.commands.whereType<SendTurn>().single;
    expect(sent.resourceReferences!.single.toJson(), {
      'pluginId': 'workbench',
      'kind': 'artifact',
      'id': 'a',
      'title': '首页',
    });
    expect(sent.references, isNull);
  });

  test('旧电脑只支持文件和跨电脑读取时提示升级，不发工作台命令和跨机引用', () async {
    desk.settings = const PeerFeatures(artifactFiles: true, resourceAccess: true, builtinPlugins: true);
    final computers = await pairAll([desk]);
    final computer = computers.all.single;
    await until(() => computer.plugins.isNotEmpty);
    await computer.setBuiltinEnabled(computer.plugin('workbench')!, true);
    expect(computers.showWorkbench, isTrue);
    expect(computer.workbenchOutdated, isTrue);
    expect(computer.snapshotProblem, ArtifactProblem.outdated);
    expect(computer.client.resourceAccess, isTrue);
    const ref = SessionMention.resource('artifact', 'a', '首页', deviceId: 'other', deviceName: '另一台');
    expect(computer.resourceIssue([ref])?.name, computer.host.name);
    expect(supportsMentions(computer.client, [], [ref], computer.host.deviceId), isFalse);
    for (final cmd in const <Command>[
      ListArtifacts(),
      ListTodos(),
      FetchNote(url: 'https://example.org'),
      SaveNote(artifactId: 'a', markdown: '草稿'),
      UpdateArtifact(artifactId: 'a', expectedVersion: 1, markdown: '修改'),
      GetTodo(todoId: 't'),
      SendTurn(
        sessionId: 's',
        text: '看一下',
        resourceReferences: [
          ResourceReference(
            pluginId: 'workbench',
            kind: 'artifact',
            id: 'a',
            title: '首页',
            source: ResourceSource(deviceId: 'other', name: '另一台'),
          ),
        ],
      ),
    ]) {
      await expectLater(computer.client.request<CommandResult>(cmd), throwsA(isA<RequestFailed>()));
      expect(desk.commands.where((c) => c.runtimeType == cmd.runtimeType), isEmpty);
    }
  });
}
