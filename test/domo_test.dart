import 'dart:convert';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:image/image.dart' as codec;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/outbox.dart';
import 'package:tenon_mobile/ui/domo_page.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_desk.dart';
import 'fake_picker.dart';

PluginInfo plugin(String id, {bool enabled = true, bool auto = false}) => PluginInfo(
  builtin: true,
  enabled: enabled,
  autoBind: auto,
  status: enabled ? PluginInfoStatus.running : PluginInfoStatus.disabled,
  manifest: PluginManifest(
    id: id,
    name: id == 'memory' ? {'zh': '记忆', 'en': 'Memory'} : id,
    version: '1',
    api: 1,
    entry: 'main.js',
    contributes: PluginContributions(coordinator: id == 'super-agent'),
  ),
);

Session agent({String? role, bool extra = false}) => session(
  's',
  title: '管家',
  projectId: 'tmp',
  more: {
    'plugins': [
      {
        'pluginId': 'super-agent',
        'projectIds': ['tmp'],
      },
      if (extra) {'pluginId': 'other'},
    ],
    if (role != null) 'superAgentSettings': {'roleInstructions': role},
  },
);

void main() {
  Future<FakeDesk> start(WidgetTester t, {bool empty = false, String name = '书房的 Mac'}) async {
    final desk = (await t.runAsync(() {
      useRealNetwork();
      return FakeDesk.start(name: name);
    }))!;
    desk
      ..collaboration = true
      ..settings = const PeerFeatures(
        superAgentSettings: true,
        projectPlugins: true,
        builtinPlugins: true,
        remoteProjects: true,
      )
      ..runtimes = [runtime('r'), runtime('codex')]
      ..sessions = empty ? [] : [agent()]
      ..answer = (req) {
        final result = switch (req.command) {
          ListPlugins() => PluginList(
            plugins: [plugin('super-agent'), plugin('memory', enabled: false), plugin('global', auto: true)],
          ),
          ListRemoteProjects() => const RemoteProjects(
            computers: [
              RemoteComputer(
                peerId: 'peer',
                name: '工作站',
                state: RemoteComputerState.online,
                projects: [RemoteComputerProjectsItem(id: 'remote', name: '远程项目')],
              ),
            ],
          ),
          _ => null,
        };
        return result == null ? null : Response(requestId: req.requestId, result: result);
      };
    return desk;
  }

  Future<Computers> launch(WidgetTester t, List<FakeDesk> desks) async {
    t.usePhone();
    final computers = await t.pairWith(desks);
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      computers.dispose();
      for (final desk in desks) {
        await t.runAsync(desk.host.close);
      }
    });
    await t.waitFor(() => computers.all.every((c) => c.sessions != null && c.plugins.isNotEmpty));
    await t.pumpWidget(TenonApp(computers));
    await t.pump();
    return computers;
  }

  Future<void> settings(WidgetTester t) async {
    await t.tapOn(find.text('管家'));
    await t.tapOn(find.byTooltip('更多'));
    await t.tapOn(find.text('Domo 设置'));
    await t.show(find.byType(DomoPage));
  }

  Message error(Request req) => Error(
    requestId: req.requestId,
    error: const CommandError(code: 'InternalError', message: 'test failed'),
  );

  testWidgets('没有 Domo 时从介绍进入，先选电脑，再选跨机项目。建好后进入空对话', (t) async {
    final a = await start(t, empty: true);
    final b = await start(t, empty: true, name: '客厅');
    await launch(t, [a, b]);
    expect(find.text('同时管几件事，把任务委派给其他 Agent'), findsOneWidget);
    await t.tapOn(find.text('新建你的第一个 Domo'));
    await t.tapOn(find.descendant(of: find.byType(BottomSheet), matching: find.text('客厅')));
    expect(t.widget<TextButton>(find.widgetWithText(TextButton, '创建')).onPressed, isNull);
    await t.enterText(find.byType(TextField).first, ' 管家 ');
    await t.tapOn(find.text('添加项目'));
    await t.tapOn(find.text('远程项目'));
    final answer = b.answer;
    b.answer = (req) => switch (req.command) {
      CreateSession() || SetSuperAgentSettings() => Response(requestId: req.requestId, result: agent()),
      _ => answer!(req),
    };
    await t.tapOn(find.text('创建'));
    await t.show(find.byType(SessionPage));
    expect(a.commands.whereType<CreateSession>(), isEmpty);
    final created = b.commands.whereType<CreateSession>().single;
    expect(created.title, '管家');
    expect(created.config?.modelId, 'small');
    expect(created.plugins!.single.projectIds, isNull);
    expect(created.plugins!.single.remoteProjects!.single.peerId, 'peer');
    expect(b.commands.whereType<SetSuperAgentSettings>().single.avatar!.value, isA<BuiltinIcon>());
    expect(b.commands.whereType<SendTurn>(), isEmpty);
  });

  testWidgets('创建被拒绝时留在表单，名字保留', (t) async {
    final desk = await start(t, empty: true);
    await launch(t, [desk]);
    await t.tapOn(find.byTooltip('新建 Domo'));
    await t.enterText(find.byType(TextField).first, '管家');
    desk.answer = (req) => req.command is CreateSession ? error(req) : null;
    await t.tapOn(find.text('创建'));
    await t.show(find.textContaining('没能创建'));
    expect(find.text('管家'), findsOneWidget);
    expect(find.byType(SessionPage), findsNothing);
  });

  testWidgets('长按打开设置，增减项目和记忆时保留另一个端刚改的绑定', (t) async {
    final desk = await start(t);
    await launch(t, [desk]);
    await t.longPress(find.text('管家'));
    await t.pumpAndSettle();
    await t.tapOn(find.text('Domo 设置'));
    await t.tapOn(find.text('添加项目'));
    await t.show(find.text('远程项目'));
    desk.sessions = [agent(extra: true)];
    desk.answer = (req) {
      if (req.command case SetSessionPlugins(:final plugins)) {
        desk.sessions = [
          Session.fromJson({
            ...agent().toJson(),
            'plugins': [for (final p in plugins) p.toJson()],
          }),
        ];
        return Response(requestId: req.requestId, result: desk.sessions.single);
      }
      return null;
    };
    await t.tapOn(find.text('远程项目'));
    await t.waitFor(() => desk.commands.whereType<SetSessionPlugins>().isNotEmpty);
    await t.show(find.byTooltip('不再负责 远程项目'));
    await t.tapOn(find.text('更多'));
    await t.ensureVisible(find.text('记忆'));
    await t.tapOn(find.text('记忆'));
    await t.waitFor(() => desk.commands.whereType<SetSessionPlugins>().length == 2);
    final bindings = desk.commands.whereType<SetSessionPlugins>().last.plugins;
    expect(bindings.map((b) => b.pluginId), ['super-agent', 'other', 'memory']);
    expect(bindings.first.projectIds, isNull);
    expect(bindings.first.remoteProjects!.single.projectId, 'remote');
  });

  testWidgets('长期要求被拒绝时留下草稿，回来能继续并保存', (t) async {
    final desk = await start(t);
    final computers = await launch(t, [desk]);
    await settings(t);
    await t.enterText(find.byType(TextField).last, '只读审查');
    desk.answer = (req) => req.command is SetSuperAgentSettings ? error(req) : null;
    await t.tapOn(find.text('保存'));
    await t.show(find.textContaining('没能保存'));
    await t.tapOn(find.byTooltip('返回'));
    expect(computers.roleDraft(computers.all.single, 's')?.text, '只读审查');
    await t.tapOn(find.byTooltip('更多'));
    await t.tapOn(find.text('Domo 设置'));
    expect(find.text('只读审查'), findsOneWidget);
    desk.answer = (req) => req.command is SetSuperAgentSettings
        ? Response(
            requestId: req.requestId,
            result: agent(role: '只读审查'),
          )
        : null;
    await t.tapOn(find.text('保存'));
    await t.show(find.text('已保存，从下一条消息起生效'));
    expect(computers.roleDraft(computers.all.single, 's'), isNull);
  });

  testWidgets('任务面板的决定不重复，摘要随插件变更刷新，返回后取消订阅', (t) async {
    final desk = await start(t);
    await launch(t, [desk]);
    var waiting = true;
    desk.answer = (req) => req.command is GetPluginView
        ? Response(
            requestId: req.requestId,
            result: PluginView(
              pluginId: 'super-agent',
              viewId: 'board',
              content: PluginListView(
                items: [
                  if (waiting)
                    const PluginViewItem(
                      id: 'a',
                      title: {'zh': '周五发吗？', 'en': 'Friday?'},
                      detail: '发版',
                      group: 'needs',
                      link: PluginSessionLink(sessionId: 's'),
                    ),
                  if (waiting)
                    const PluginViewItem(id: 'a', title: '发版', group: 'tasks', tone: PluginViewItemTone.waiting),
                  const PluginViewItem(id: 'b', title: '校对', group: 'tasks', status: '在做', detail: '已看两页'),
                  const PluginViewItem(id: 'c', title: '构建', group: 'tasks', tone: PluginViewItemTone.error),
                ],
              ),
            ),
          )
        : null;
    await t.tapOn(find.text('管家'));
    await t.tapOn(find.byTooltip('委派的任务'));
    await t.show(find.text('1 个在做，1 个出错，1 个等你'));
    expect(find.text('发版'), findsOneWidget);
    expect(find.text('周五发吗？'), findsOneWidget);
    expect(find.text('在做 · 已看两页'), findsOneWidget);
    waiting = false;
    desk.send(const PluginViewChanged(pluginId: 'super-agent', viewId: 'board', sessionId: 's'));
    await t.show(find.text('1 个在做，1 个出错'));
    expect(find.text('发版'), findsNothing);
    await t.tapOn(find.byTooltip('返回'));
    await t.waitFor(() => desk.commands.whereType<GetPluginView>().last.subscribe == false);
  });

  testWidgets('项目保存时先启用内置记忆，保留别处新加的插件，全局开启项锁定', (t) async {
    final desk = await start(t, empty: true);
    await launch(t, [desk]);
    await t.longPress(find.text('tenon'));
    await t.pumpAndSettle();
    await t.tapOn(find.text('编辑项目'));
    await t.ensureVisible(find.text('记忆'));
    await t.tapOn(find.text('记忆'));
    expect(find.text('已对所有对话生效，在插件页修改。'), findsOneWidget);
    desk.projects = [
      const Project(id: 'p', deviceId: 'host', name: 'tenon', path: '/tenon', pluginIds: ['other']),
    ];
    desk.answer = (req) =>
        req.command is SetPluginEnabled ? Response(requestId: req.requestId, result: plugin('memory')) : null;
    await t.tapOn(find.text('保存'));
    await t.waitFor(() => desk.commands.whereType<UpdateProject>().isNotEmpty);
    expect(desk.commands.whereType<SetPluginEnabled>().single.pluginId, 'memory');
    expect(desk.commands.whereType<UpdateProject>().single.pluginIds, ['other', 'memory']);
  });

  testWidgets('保存后立即返回，收到成功回复才清掉草稿', (t) async {
    final desk = await start(t);
    final computers = await launch(t, [desk]);
    final computer = computers.all.single;
    await settings(t);
    Request? held;
    desk.answer = (req) {
      if (req.command is! SetSuperAgentSettings) return null;
      held = req;
      return const Pong();
    };
    await t.enterText(find.byType(TextField).last, '先跑测试');
    await t.tapOn(find.text('保存'));
    await t.waitFor(() => held != null);
    await t.tapOn(find.byTooltip('返回'));
    expect(find.byType(DomoPage), findsNothing);
    expect(find.textContaining('长期要求还没保存'), findsNothing);
    desk.send(
      Response(
        requestId: held!.requestId,
        result: agent(role: '先跑测试'),
      ),
    );
    await t.waitFor(() => computer.sessions!.single.superAgentSettings?.roleInstructions == '先跑测试');
    expect(computers.roleDraft(computer, 's'), isNull);
  });

  testWidgets('发送前才在原对话切换 Agent，切换失败仍保留消息', (t) async {
    final desk = await start(t);
    final computers = await launch(t, [desk]);
    await settings(t);
    await t.tapOn(find.text('Agent'));
    await t.tapOn(find.text('Codex'));
    await t.tapOn(find.byTooltip('返回'));
    expect(desk.commands.whereType<Handoff>(), isEmpty);
    final chat = computers.all.single.conversation('s');
    await t.waitFor(() => chat.live);
    desk.answer = (req) => req.command is Handoff ? error(req) : null;
    chat.draft.text = '核对版本';
    chat.send();
    await t.waitFor(() => chat.failure != null);
    expect(chat.draft.text, '核对版本');
    expect(desk.commands.whereType<Handoff>().single.toRuntimeId, 'codex');
    expect(desk.commands.whereType<SendTurn>(), isEmpty);
    desk.answer = (req) => req.command is Handoff
        ? Response(requestId: req.requestId, result: Session.fromJson({...agent().toJson(), 'runtimeId': 'codex'}))
        : null;
    chat.send();
    await t.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    expect(chat.session?.runtimeId, 'codex');
  });

  testWidgets('取消换 Agent 后保留之前改的权限', (t) async {
    final desk = await start(t);
    final computers = await launch(t, [desk]);
    final computer = computers.all.single;
    await t.tapOn(find.text('管家'));
    final chat = computer.conversation('s');
    await t.waitFor(() => chat.live);
    final session = chat.session!;
    chat.configure(session, const SessionConfig(permissionMode: PermissionMode.autoAcceptEdits));
    chat.switchAgent(
      session,
      computer.runtimeById('codex')!,
      null,
      const SessionConfig(permissionMode: PermissionMode.fullAccess),
    );
    await t.pump();
    await t.tapOn(find.textContaining('取消'));
    expect(chat.handoff.runtime, isNull);
    expect(chat.configOf(session).permissionMode, PermissionMode.autoAcceptEdits);
  });

  testWidgets('换 Agent 期间不能把排队的消息退回输入框', (t) async {
    final desk = await start(t);
    final computers = await launch(t, [desk]);
    final computer = computers.all.single;
    final chat = computer.conversation('s')..open();
    await t.waitFor(() => chat.live);
    final item = Queued(id: 'q', text: '排队的', files: const [], partners: const []);
    chat.box
      ..paused = true
      ..items.add(item);
    chat.switchAgent(chat.session!, computer.runtimeById('codex')!, null, const SessionConfig());
    Request? held;
    desk.answer = (req) {
      if (req.command is! Handoff) return null;
      held = req;
      return const Pong();
    };
    chat.draft.text = '核对版本';
    chat.send();
    await t.waitFor(() => held != null);
    chat.remove(item, edit: true);
    expect(chat.draft.text, '核对版本');
    expect(chat.box.items, hasLength(2));
    expect(chat.box.items.first.sent, isA<Handoff>());
    expect(chat.box.items.first.direct, isTrue);
    expect(chat.box.items.last, same(item));
    desk.answer = null;
    desk.send(
      Response(requestId: held!.requestId, result: Session.fromJson({...agent().toJson(), 'runtimeId': 'codex'})),
    );
    await t.waitFor(() => desk.commands.whereType<SendTurn>().isNotEmpty);
    expect(desk.commands.whereType<SendTurn>().single.text, '核对版本');
  });

  testWidgets('别处刚改过长期要求时显示已保存版本，不直接覆盖', (t) async {
    final desk = await start(t);
    await launch(t, [desk]);
    await settings(t);
    await t.enterText(find.byType(TextField).last, '本机修改');
    desk.sessions = [agent(role: '其他端修改')];
    await t.tapOn(find.text('保存'));
    await t.show(find.textContaining('其他端修改'));
    expect(find.text('本机修改'), findsOneWidget);
    expect(desk.commands.whereType<SetSuperAgentSettings>(), isEmpty);
  });

  testWidgets('从相册选择 Domo 头像，裁成正方形，只提交头像', (t) async {
    final desk = await start(t);
    await launch(t, [desk]);
    await settings(t);
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = FakePicker(codec.encodePng(codec.Image(width: 600, height: 300)));
    addTearDown(() => FilePickerPlatform.instance = previous);
    desk.answer = (req) =>
        req.command is SetSuperAgentSettings ? Response(requestId: req.requestId, result: agent()) : null;
    await t.tapOn(mark('换头像'));
    expect(find.text('几何'), findsOneWidget);
    expect(find.text('木头'), findsOneWidget);
    await t.ensureVisible(find.text('从相册选择'));
    await t.tapOn(find.text('从相册选择'));
    await t.show(find.byKey(const ValueKey('crop')));
    await t.tapOn(find.text('保存'));
    await t.waitFor(() => desk.commands.whereType<SetSuperAgentSettings>().isNotEmpty);
    final update = desk.commands.whereType<SetSuperAgentSettings>().single;
    expect(update.roleInstructions, isNull);
    final data = base64Decode((update.avatar!.value as AvatarUpload).data);
    final image = codec.decodeImage(data)!;
    expect((image.width, image.height), (256, 256));
    expect(data.length, lessThanOrEqualTo(64 * 1024));
  });

  testWidgets('建好后设置没存成，保留长期要求并进入对话，不重复创建', (t) async {
    final desk = await start(t, empty: true);
    final computers = await launch(t, [desk]);
    await t.tapOn(find.byTooltip('新建 Domo'));
    await t.enterText(find.byType(TextField).first, '管家');
    await t.tapOn(find.text('长期要求'));
    await t.enterText(find.byType(TextField).last, '先核对');
    desk.answer = (req) => switch (req.command) {
      CreateSession() => Response(requestId: req.requestId, result: agent()),
      SetSuperAgentSettings() => error(req),
      _ => null,
    };
    await t.tapOn(find.text('创建'));
    await t.show(find.byType(SessionPage));
    expect(computers.roleDraft(computers.all.single, 's')?.text, '先核对');
    expect(desk.commands.whereType<CreateSession>(), hasLength(1));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('Domo 已建好'), findsOneWidget);
  });

  testWidgets('更多里可以直接修改这台电脑的自动整理，展开才读附加内容', (t) async {
    final desk = await start(t);
    desk.settings = const PeerFeatures(contextRefresh: true, superAgentSettings: true);
    await launch(t, [desk]);
    await settings(t);
    desk.answer = (req) {
      final result = switch (req.command) {
        GetContextSettings() => const ContextSettings(autoRefreshPercent: 80),
        SetContextSettings(:final autoRefreshPercent) => ContextSettings(autoRefreshPercent: autoRefreshPercent),
        GetSessionInjections() => const SessionInjections(
          sessionId: 's',
          delegationToolsEnabled: true,
          estimated: true,
          items: [],
          totalEstimatedTokens: 0,
        ),
        _ => null,
      };
      return result == null ? null : Response(requestId: req.requestId, result: result);
    };
    await t.tapOn(find.text('更多'));
    await t.show(find.text('80%'));
    await t.ensureVisible(find.text('80%'));
    await t.tapOn(find.text('80%'));
    await t.tapOn(find.text('75%'));
    await t.waitFor(() => desk.commands.whereType<SetContextSettings>().isNotEmpty);
    expect(desk.commands.whereType<GetSessionInjections>(), isEmpty);
    await t.ensureVisible(find.text('Tenon 附加的内容'));
    await t.tapOn(find.text('Tenon 附加的内容'));
    await t.show(find.textContaining('数字是估算'));
  });

  testWidgets('旧版电脑禁用删除 Domo 并提示升级', (t) async {
    final desk = await start(t);
    desk.sessionDeletion = false;
    await launch(t, [desk]);
    await settings(t);
    final deleteBtn = find.text('删除“管家”…');
    await t.ensureVisible(deleteBtn);
    await t.pumpAndSettle();
    expect(find.textContaining('版本较旧，暂不支持删除 Domo'), findsOneWidget);
    final button = t.widget<OutlinedButton>(find.ancestor(of: deleteBtn, matching: find.byType(OutlinedButton)));
    expect(button.onPressed, isNull);
  });

  testWidgets('删除 Domo 弹窗展示统计、进行中提示与必选复选框，确认后级联清理并退出设置页', (t) async {
    final desk = await start(t);
    final topic = session('t1', title: '讨论话题', projectId: 'tmp', more: {'topicOf': 's', 'canDelegate': false});
    final pinnedTask = session(
      'task1',
      title: '置顶任务',
      pinned: true,
      more: {
        'delegatedFrom': {'sessionId': 's', 'delegationId': 'd1'},
      },
    );
    final forked = session(
      'fork1',
      title: '独立分叉',
      more: {
        'forkedFrom': {
          'sessionId': 'task1',
          'at': {'kind': 'turn', 'id': 'turn1'},
          'throughSeq': 1,
          'method': 'native',
          'replayedTokens': 0,
        },
      },
    );
    desk.sessions = [agent(), topic, pinnedTask, forked];
    desk.activities = [activity('task1', status: ExecutionStatus.running)];
    final computers = await launch(t, [desk]);
    await settings(t);

    final trigger = find.text('删除“管家”…');
    await t.ensureVisible(trigger);
    await t.tapOn(trigger);
    await t.show(find.text('将会永久删除（不可恢复）'));

    expect(find.textContaining('1 个话题 · 1 个本机任务'), findsOneWidget);
    expect(find.textContaining('当前有 1 个对话或后台命令正在运行'), findsOneWidget);
    expect(find.textContaining('1 个话题和 1 个本机派出的任务'), findsOneWidget);
    expect(find.textContaining('Agent 原生对话记录与配置'), findsOneWidget);

    // 未勾选复选框时，“永久删除”按钮禁用。
    final confirmFinder = find.ancestor(of: find.text('永久删除'), matching: find.byType(FilledButton));
    expect(t.widget<FilledButton>(confirmFinder).onPressed, isNull);

    // 勾选复选框后可点击，确认后发送 DeleteSession 并退出设置页与主对话。
    await t.tapOn(find.textContaining('我知道删除后无法恢复'));
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(confirmFinder).onPressed, isNotNull);

    await t.tapOn(find.text('永久删除'));
    await t.waitFor(() => desk.commands.whereType<DeleteSession>().isNotEmpty);
    await t.pumpAndSettle();

    expect(find.byType(DomoPage), findsNothing);
    expect(find.byType(SessionPage), findsNothing);
    final remaining = computers.all.single.sessions!.map((s) => s.id).toList();
    expect(remaining, ['fork1']);
  });

  testWidgets('收到远端 SessionsDeleted 推送时立刻退出被删 Domo 对话并清理缓存', (t) async {
    final desk = await start(t);
    final computers = await launch(t, [desk]);
    await t.tapOn(find.text('管家'));
    await t.show(find.byType(SessionPage));

    desk.sessions = [];
    desk.send(const SessionsDeleted(sessionIds: ['s']));
    await t.waitFor(() => computers.all.single.sessions!.isEmpty);
    await t.pump();

    expect(find.byType(SessionPage), findsNothing);
    expect(computers.all.single.sessions, isEmpty);
  });

  testWidgets('归档唯一话题后打开删除确认框，仍准确显示该已归档话题计数且不计入运行中', (t) async {
    final desk = await start(t);
    final archivedTopic = session(
      't-archived',
      title: '已归档话题',
      projectId: 'tmp',
      more: {'topicOf': 's', 'canDelegate': false, 'archived': true, 'background': true},
    );
    desk.sessions = [agent(), archivedTopic];
    final computers = await launch(t, [desk]);
    // 确认普通列表里不含已归档话题。
    expect(computers.all.single.sessions!.map((s) => s.id), ['s']);

    await settings(t);
    final trigger = find.text('删除“管家”…');
    await t.ensureVisible(trigger);
    await t.tapOn(trigger);
    await t.show(find.text('• 1 个话题'));
    expect(find.text('书房的 Mac · 1 个话题'), findsOneWidget);

    expect(find.textContaining('无话题和本机任务'), findsNothing);
    expect(find.textContaining('当前有'), findsNothing);
    expect(desk.commands.whereType<ListSessions>().any((c) => c.includeArchived == true), isTrue);
  });
}
