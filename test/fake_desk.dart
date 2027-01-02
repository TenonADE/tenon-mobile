import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tenon_mobile/main.dart';
import 'package:tenon_mobile/state/computers.dart';
import 'package:tenon_mobile/state/conversation.dart';
import 'package:tenon_mobile/state/timeline.dart';
import 'package:tenon_mobile/ui/home_page.dart';
import 'package:tenon_mobile/ui/session_page.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'fake_host.dart';

Session session(
  String id, {
  String? title,
  String projectId = 'p',
  bool? pinned,
  String? parent,
  int? createdAt,
  int? updatedAt,
  Map<String, Object?> more = const {},
}) => Session.fromJson({
  'type': 'Session',
  'id': id,
  'projectId': projectId,
  'runtimeId': 'r',
  'title': ?title,
  'kind': parent == null ? 'main' : 'subagent',
  'readOnly': parent != null,
  'canDelegate': parent == null,
  'parentSessionId': ?parent,
  'pinned': ?pinned,
  'createdAt': ?createdAt,
  'updatedAt': ?updatedAt,
  'config': {'permissionMode': 'auto', 'planMode': false},
  ...more,
});

ActivitySummary activity(String id, {ExecutionStatus? status, int waiting = 0, int? updatedAt, String? text}) =>
    ActivitySummary(sessionId: id, status: status, waitingCount: waiting, updatedAt: updatedAt, text: text);

/// 在会话 [sessionId] 的条目 [itemId] 里搜到 [word]，[text] 是它所在的那句话。
MessageMatch match(String sessionId, String itemId, String text, String word) => MessageMatch(
  sessionId: sessionId,
  itemId: itemId,
  role: MessageMatchRole.assistant,
  snippet: text,
  matchStart: text.indexOf(word),
  matchEnd: text.indexOf(word) + word.length,
);

/// 一个 Domo，要把 [FakeDesk.coordinator] 设为 `lead`。
Session domo(String id, {String? title}) => session(
  id,
  title: title,
  projectId: 'tmp',
  more: {
    'plugins': [
      {'pluginId': 'lead'},
    ],
  },
);

Runtime runtime(
  String id, {
  String? harness,
  String? status,
  List<String> modes = const ['approval-required', 'auto-accept-edits', 'auto', 'full-access'],
  String? defaultMode = 'auto-accept-edits',
  bool planMode = false,
  bool steer = false,
}) => Runtime.fromJson({
  'type': 'Runtime',
  'id': id,
  'deviceId': 'host',
  'harness': harness ?? id,
  'accountId': 'default',
  'discoveryStatus': ?status,
  'defaultModelId': 'small',
  'models': [
    for (final model in ['small', 'big']) {'id': model, 'label': model.toUpperCase(), 'optionDescriptors': <Object>[]},
    {
      'id': 'deep',
      'label': 'DEEP',
      'optionDescriptors': [
        _effort(['low', 'high', 'max']),
        {'type': 'boolean', 'id': 'fast', 'label': 'Fast mode'},
      ],
    },
    {
      'id': 'wide',
      'label': 'WIDE',
      'optionDescriptors': [
        {
          ..._effort(['low', 'high']),
          'defaultValue': 'low',
        },
      ],
    },
  ],
  'capabilities': {
    for (final name in [
      'resume',
      'sessionMcp',
      'disableBuiltinTools',
      'nativeRemoteExec',
      'permissionRequest',
      'subSessions',
      'usageReport',
      'reasoning',
      'plan',
      'subagents',
      'fork',
      'contextCompaction',
      'imageInput',
    ])
      name: false,
    'planMode': planMode,
    'steer': steer,
    'permissionModes': modes,
    'defaultPermissionMode': ?defaultMode,
  },
});

Map<String, Object?> _effort(List<String> ids) => {
  'type': 'select',
  'id': 'effort',
  'label': 'Reasoning effort',
  'options': [
    for (final id in ids) {'id': id, 'label': id},
  ],
};

/// 测试用的电脑，带会话列表和活动摘要。
class FakeDesk {
  FakeDesk._(this.host) {
    host.onMessage = _answer;
  }

  static Future<FakeDesk> start({String name = '书房的 Mac'}) async => FakeDesk._(await FakeHost.start(name: name));

  final FakeHost host;
  // 用启动电脑时的真实时钟等 WebSocket 关闭握手，避免超时计时器留在组件测试的假时钟里。
  final _socketZone = Zone.current;

  /// 不为 null 时用它配对，例如只走 relay 的邀请。
  String? invite;
  List<Session> sessions = [];
  final _activities = <String, ActivitySummary>{};
  final items = <String, List<SessionItem>>{};

  /// 各会话快照里的会话、Run 和轮次。
  final entities = <String, List<Entity>>{};

  /// 各会话最近一次报告的用量。
  final usage = <String, UsageUpdated>{};

  /// 会话 `s` 的模型请求，从新到旧。
  List<UsageRecord> requests = [];
  SessionUsageOverview? usageOverview;
  bool pluginPanels = false;

  /// 为 false 时模拟没有活动摘要的旧版电脑。
  bool reportsActivity = true;
  bool reportsCache = true;
  bool collaboration = false;
  bool fileSearch = false;
  bool remoteProjects = false;
  bool steerReferences = true;
  bool sessionImages = true;
  bool attachments = true;
  final _received = <String, int>{};
  RelayTier? relayTier;
  PeerFeatures settings = const PeerFeatures();

  /// 为 false 时模拟不支持永久删除 Domo 的旧版电脑。
  bool sessionDeletion = true;
  bool sessionWorktree = true;

  /// 这台电脑上的搭档，为 null 时模拟没有搭档的旧版电脑。
  List<Partner>? partners = [];

  bool heartbeat = false;
  int pings = 0;

  /// 搜消息内容的结果，为 null 时模拟不能搜的旧版电脑。
  Future<MessageMatches> Function(SearchMessages command)? search;

  /// 手机不再等结果的请求。
  final cancelled = <String>[];

  /// `ReadLogs` 返回的日志数据，为 null 时返回空日志。
  LogData? logs;

  List<Project> projects = const [
    Project(id: 'p', deviceId: 'host', name: 'tenon', path: '/tenon'),
    Project(id: 'tmp', deviceId: 'host', name: 'tmp', path: '/tmp', kind: ProjectKind.scratch),
  ];
  List<Runtime> runtimes = [];

  /// 能让会话成为 Domo 的插件。
  String? coordinator;

  /// 返回不为 null 时代替默认的回复。
  Message? Function(Request request)? answer;

  /// 不为 null 时，列表响应发出后立即调用。
  void Function()? afterList;
  final commands = <Command>[];

  /// 给了额度的流，之前推的事件会被丢弃。
  final credited = <String>{};
  late void Function(Message) send;

  set activities(List<ActivitySummary> all) {
    _activities.clear();
    for (final activity in all) {
      _activities[activity.sessionId] = activity;
    }
  }

  /// 在一个会话里追加一个事件。要等会话页给出额度。
  void emit(SessionEvent event) => send(StreamData(streamId: event.sessionId, event: event));

  void push(ActivitySummary activity) {
    _activities[activity.sessionId] = activity;
    send(ActivityUpdated(activity: activity));
  }

  /// 和真实的电脑一样，先推送新列表，再回复。
  PartnerList _changePartners(List<Partner> next) {
    partners = next;
    send(PartnersUpdated(partners: next));
    return PartnerList(partners: next);
  }

  Runtime _favor(String id, List<String> modelIds) {
    final next = Runtime.fromJson({
      ...runtimes.firstWhere((item) => item.id == id).toJson(),
      'favoriteModelIds': modelIds,
    });
    runtimes = [for (final item in runtimes) item.id == id ? next : item];
    return next;
  }

  void changeSessions(List<Session> next) {
    sessions = next;
    send(const ListChanged(list: ListChangedList.sessions));
  }

  /// 归档或恢复一个会话。
  void archive(String id, bool archived) => changeSessions([
    for (final session in sessions)
      session.id == id ? Session.fromJson({...session.toJson(), 'archived': archived}) : session,
  ]);

  /// 断网，重连的请求一直没有回音。返回恢复的函数。
  void Function() cut() {
    WebSocket? stalled;
    host.onMessage = (message, _) {
      if (message is Hello) stalled = host.sockets.last;
    };
    _socketZone.run(host.sockets.last.close);
    return () {
      host.onMessage = _answer;
      // 只有丢了 Hello 的连接需要重拨，还在握手的连接可以直接应答。
      if (stalled != null) _socketZone.run(stalled!.close);
    };
  }

  /// [before] 之前或最近的 [limit] 条，以及更早的里面还在等处理的。
  Snapshot _snapshot(String sessionId, int limit, String? before) {
    var all = items[sessionId] ?? const <SessionItem>[];
    if (before != null) all = all.takeWhile((item) => item.id != before).toList();
    final start = max(0, all.length - limit);
    return Snapshot(
      sessionId: sessionId,
      cursor: 1,
      entities: entities[sessionId] ?? const [],
      usage: usage[sessionId],
      items: all.sublist(start),
      before: start == 0 ? null : all[start].toJson()['id']! as String,
      outsideItems: start == 0
          ? null
          : all
                .take(start)
                .where(
                  (item) =>
                      isWaiting(item) ||
                      item is DelegationItem &&
                          (item.status == ItemStatus.running || item.status == ItemStatus.pending),
                )
                .toList(),
    );
  }

  UsageRequestPage _usagePage(int start, int limit) => UsageRequestPage(
    requests: requests.skip(start).take(limit).toList(),
    nextCursor: start + limit < requests.length ? '${start + limit}' : null,
  );

  AttachmentUpload _upload(UploadAttachment chunk) {
    final UploadAttachment(:attachmentId, :name, :size, :offset, :data) = chunk;
    var received = _received[attachmentId] ?? 0;
    if (offset == received) {
      received += base64Decode(data).length;
      _received[attachmentId] = received;
    }
    return AttachmentUpload(
      received: received,
      attachment: received == size
          ? Attachment(id: attachmentId, name: name, size: size, mimeType: 'application/octet-stream')
          : null,
    );
  }

  void _answer(Message message, void Function(Message) reply) {
    send = reply;
    if (message is Hello) {
      return reply(
        Welcome(
          versions: protocolVersions,
          version: 4,
          relayTier: relayTier,
          features: PeerFeatures(
            relayService: true,
            sessionManagement: true,
            sessionImport: settings.sessionImport,
            sessionCollaboration: collaboration,
            sessionOrganization: true,
            projectRemoval: true,
            projectDirectories: relayTier != RelayTier.ordinary,
            projectSetup: relayTier != RelayTier.ordinary,
            displaySettings: true,
            projectAvatars: true,
            plugins: relayTier != RelayTier.ordinary,
            superAgentSettings: settings.superAgentSettings,
            builtinPlugins: settings.builtinPlugins,
            unifiedWorkbench: settings.unifiedWorkbench,
            resourceAccess: settings.resourceAccess,
            artifactFiles: settings.artifactFiles,
            remoteRun: settings.remoteRun,
            questionBatches: settings.questionBatches ?? true,
            agentApproval: settings.agentApproval,
            assistSettings: settings.assistSettings,
            inputSuggestions: settings.inputSuggestions,
            instructionSettings: settings.instructionSettings,
            questionCards: settings.questionCards,
            proxySettings: settings.proxySettings,
            contextRefresh: settings.contextRefresh,
            backgroundTasks: true,
            sessionActivity: reportsActivity,
            sessionOverview: reportsActivity && reportsCache,
            snapshotPaging: true,
            sessionImages: sessionImages && relayTier != RelayTier.ordinary,
            attachments: attachments && relayTier != RelayTier.ordinary,
            heartbeat: heartbeat,
            topics: true,
            sessionDeletion: sessionDeletion,
            sessionWorktree: sessionWorktree,
            partners: partners != null,
            inputCommands: true,
            steerReferences: steerReferences,
            fileSearch: fileSearch && relayTier != RelayTier.ordinary,
            remoteProjects: remoteProjects || settings.remoteProjects == true,
            favoriteModels: true,
            logExport: true,
            messageSearch: search != null,
            usageHistory: true,
            pluginPanels: pluginPanels && relayTier != RelayTier.ordinary,
          ),
        ),
      );
    }
    if (message is Ping) {
      pings++;
      return reply(const Pong());
    }
    if (message is Credit) credited.add(message.streamId);
    if (message is Cancel) cancelled.add(message.requestId);
    if (message is! Request) return;
    commands.add(message.command);
    if (answer?.call(message) case final custom?) return reply(custom);
    if (message.command case final SearchMessages command) {
      return unawaited(
        search!(command).then(
          (result) => reply(Response(requestId: message.requestId, result: result)),
          onError: (_) => reply(
            Error(
              requestId: message.requestId,
              error: const CommandError(code: 'InternalError', message: 'Request failed'),
            ),
          ),
        ),
      );
    }
    if (message.command case UpdateSession(:final sessionId, archived: true)) {
      final target = sessions.where((s) => s.id == sessionId).firstOrNull;
      final coord = coordinator ?? 'super-agent';
      if (target != null && target.topicOf == null && target.plugins?.any((p) => p.pluginId == coord) == true) {
        return reply(
          Error(
            requestId: message.requestId,
            error: const CommandError(code: 'Forbidden', message: 'Domo sessions cannot be archived'),
          ),
        );
      }
    }
    if (message.command case DeleteSession(:final sessionId)) {
      if (!sessionDeletion) {
        return reply(
          Error(
            requestId: message.requestId,
            error: const CommandError(code: 'PeerUnsupported', message: 'Upgrade the daemon to delete Domo sessions'),
          ),
        );
      }
      final target = sessions.where((s) => s.id == sessionId).firstOrNull;
      if (target == null) {
        return reply(
          Error(
            requestId: message.requestId,
            error: const CommandError(code: 'NotFound', message: 'Unknown session'),
          ),
        );
      }
      final coord = coordinator ?? 'super-agent';
      if (target.topicOf != null || target.plugins?.any((p) => p.pluginId == coord) != true) {
        return reply(
          Error(
            requestId: message.requestId,
            error: const CommandError(code: 'Forbidden', message: 'Only Domo sessions can be deleted'),
          ),
        );
      }
      final dropped = <String>{sessionId};
      var grew = true;
      while (grew) {
        grew = false;
        for (final s in sessions) {
          if (dropped.contains(s.id)) continue;
          final parentId =
              s.parentSessionId ?? s.topicOf ?? (s.delegatedFrom?.peerId == null ? s.delegatedFrom?.sessionId : null);
          if (parentId != null && dropped.contains(parentId)) {
            dropped.add(s.id);
            grew = true;
          }
        }
      }
      sessions = [
        for (final s in sessions)
          if (!dropped.contains(s.id)) s,
      ];
      final ids = dropped.toList();
      reply(
        Response(
          requestId: message.requestId,
          result: SessionDeleted(sessionIds: ids),
        ),
      );
      reply(SessionsDeleted(sessionIds: ids));
      reply(const ListChanged(list: ListChangedList.sessions));
      return;
    }
    if (message.command case ReadAvatar()) {
      return reply(
        Error(
          requestId: message.requestId,
          error: const CommandError(code: 'NotFound', message: 'No uploaded avatar'),
        ),
      );
    }
    final result = switch (message.command) {
      UploadAttachment chunk => _upload(chunk),
      ListProjects() => ListProjectsResult(projects: projects),
      ListPlugins() => PluginList(
        plugins: [
          if (coordinator case final id?)
            PluginInfo.fromJson({
              'type': 'PluginInfo',
              'manifest': {
                'id': id,
                'name': id,
                'version': '1.0.0',
                'api': 1,
                'entry': 'index.js',
                'contributes': {'coordinator': true},
              },
              'enabled': true,
              'peer': false,
              'status': 'running',
            }),
        ],
      ),
      ListRuntimes() => ListRuntimesResult(runtimes: runtimes),
      SetFavoriteModels(:final runtimeId, :final modelIds) => _favor(runtimeId, modelIds),
      ListPartners() => PartnerList(partners: partners!),
      SavePartner(:final partner) => _changePartners([...partners!.where((item) => item.id != partner.id), partner]),
      RemovePartner(:final partnerId) => _changePartners([...partners!.where((item) => item.id != partnerId)]),
      ListSessions(:final includeArchived) => ListSessionsResult(
        sessions: [
          for (final session in sessions)
            if ((includeArchived ?? false) || !(session.archived ?? false)) session,
        ],
        activities: reportsActivity
            ? [for (final Session(:id) in sessions) _activities[id] ?? ActivitySummary(sessionId: id, waitingCount: 0)]
            : null,
      ),
      GetSnapshot(:final sessionId, :final limit, :final before) => _snapshot(sessionId, limit!, before),
      Subscribe(:final sessionId) => Subscribed(streamId: sessionId, highWater: 1),
      UpdateSession(:final sessionId) => sessions.firstWhere((session) => session.id == sessionId),
      GetGlobalDelegationTools() => const GlobalDelegationTools(enabled: true),
      UpdateProject(:final projectId) => projects.firstWhere((project) => project.id == projectId),
      ListUsageRequests(overview: true, :final limit) when usageOverview != null => UsageRequestPage(
        requests: requests.take(limit!).toList(),
        overview: usageOverview,
      ),
      ListUsageRequests(:final cursor, :final limit) => _usagePage(int.parse(cursor ?? '0'), limit!),
      ReadLogs() => logs ?? const LogData(data: '', truncated: false),
      _ => const Ok(),
    };
    reply(Response(requestId: message.requestId, result: result));
    if (message.command is ListSessions) afterList?.call();
  }
}

/// 1×1 的 PNG。
final pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// 向 App 通知手机换到了哪种网络。
late MockStreamHandlerEventSink phoneNetwork;

/// 让测试里的连接走真实网络，并从空的存储开始。手机一开始在 Wi-Fi 上。
void useRealNetwork() {
  // 组件测试没有原生 WebRTC。允许插件订阅事件，创建连接时仍会返回“不支持”。
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(
    const EventChannel('FlutterWebRTC.Event'),
    MockStreamHandler.inline(onListen: (_, _) {}),
  );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(
    const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
    MockStreamHandler.inline(
      onListen: (_, events) {
        phoneNetwork = events..success(['wifi']);
      },
    ),
  );
  // 测试环境默认拦截所有网络请求。
  HttpOverrides.global = null;
  FlutterSecureStorage.setMockInitialValues({});
  PackageInfo.setMockInitialValues(
    appName: 'Tenon',
    packageName: 'tenon',
    version: '1.2.3',
    buildNumber: '4',
    buildSignature: '',
  );
}

/// 和 [desks] 配好对，等列表都读到。测试结束时断开。
Future<Computers> pairAll(List<FakeDesk> desks) async {
  final computers = await Computers.load();
  addTearDown(() async {
    computers.dispose();
    for (final desk in desks) {
      await desk.host.close();
    }
  });
  for (final desk in desks) {
    await computers.pair(desk.invite ?? desk.host.link());
  }
  await until(
    () => computers.all.every(
      (computer) =>
          computer.live && computer.projects.isNotEmpty && computer.harnesses.length == computer.runtimes.length,
    ),
  );
  return computers;
}

/// 打开第一台电脑上的会话 [id]，等内容和订阅都追平。
Future<Conversation> openSession(Computers computers, FakeDesk desk, [String id = 's']) async {
  final computer = computers.all.first;
  final chat = computer.conversation(id)..open(opened: computer.find(id, on: computer)!.session);
  await until(() => chat.live && desk.credited.contains(id));
  return chat;
}

/// 让本机和真实 socket 上已经发出的消息都处理完。
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

extension RealSockets on WidgetTester {
  /// 中文界面，390×844。
  void usePhone() {
    platformDispatcher.localesTestValue = const [Locale('zh')];
    addTearDown(platformDispatcher.clearLocalesTestValue);
    view.physicalSize = const Size(390 * 3, 844 * 3);
    addTearDown(view.reset);
  }

  /// 真实的 socket 不受测试时钟控制，收到后又要推进测试时钟才会处理。
  Future<void> waitFor(bool Function() ready) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await pump(const Duration(milliseconds: 20));
    }
    expect(ready(), isTrue);
  }

  /// 外接键盘按住 [modifier] 再按 Enter，返回 App 有没有接住。
  Future<bool> pressEnter({LogicalKeyboardKey? modifier}) async {
    if (modifier != null) await sendKeyDownEvent(modifier);
    final handled = await sendKeyDownEvent(LogicalKeyboardKey.enter);
    await sendKeyUpEvent(LogicalKeyboardKey.enter);
    if (modifier != null) await sendKeyUpEvent(modifier);
    await pump();
    return handled;
  }

  Future<void> show(Finder finder) async {
    await waitFor(() => finder.evaluate().isNotEmpty);
    expect(finder, findsOneWidget);
  }

  /// 等审批卡片停稳再点一下，等页面切换的动画放完。
  Future<void> tapOn(Finder finder) async {
    await show(finder);
    // 刚显示的下一帧还可能移位。
    await pump();
    await pump(const Duration(milliseconds: 320));
    await tap(finder);
    await pump();
    await pump(const Duration(seconds: 1));
  }

  /// 打开第一台电脑上的会话 `s`，等它显示出 [until]。
  Future<Computers> openChat(List<FakeDesk> desks, Finder until) async {
    final computers = await pairWith(desks);
    addTearDown(() async {
      await pumpWidget(const SizedBox());
      computers.dispose();
      await runAsync(() => Future.wait([for (final desk in desks) desk.host.close()]));
    });
    await waitFor(() => computers.all.every((computer) => computer.sessions != null));
    final computer = computers.all.first;
    await pumpWidget(TenonApp(computers));
    await pump();
    SessionPage.open(
      // 同一个测试里第二次打开时，首页盖在上一个对话下面。
      element(find.byType(HomePage, skipOffstage: false)),
      computer,
      computer.sessions!.firstWhere((session) => session.id == 's'),
    );
    await pump();
    await pump(const Duration(seconds: 1));
    await waitFor(() => until.evaluate().isNotEmpty);
    return computers;
  }

  Future<Computers> pairWith(List<FakeDesk> desks) async => (await runAsync(() async {
    final computers = await Computers.load();
    for (final desk in desks) {
      await computers.pair(desk.invite ?? desk.host.link());
    }
    return computers;
  }))!;
}
