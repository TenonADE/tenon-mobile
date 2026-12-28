import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import 'app_shell.dart';
import 'card.dart';
import 'connection_notice.dart';
import 'domo_tasks_page.dart';
import 'harness_mark.dart';
import 'home_page.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'mention_field.dart';
import 'plan_steps.dart';
import 'request_rows.dart';
import 'tall_row.dart';
import 'theme.dart';
import 'timeline_view.dart';
import 'tokens.gen.dart';
import 'wall.dart';

/// 一个任务的对话。
class SessionPage extends StatefulWidget {
  const SessionPage(this.computer, this.session, {super.key, this.title});

  final Computer computer;
  final Session session;

  /// 原生子 Agent 使用卡片里的名称或摘要，其余对话用它补充缺失的标题。
  final String? title;

  static _SessionPageState? _opened(Computer computer, String id) => _SessionPageState._all
      .where(
        (page) =>
            page.widget.computer == computer && page.widget.session.id == id && ModalRoute.of(page.context)!.isActive,
      )
      .firstOrNull;

  /// 回到已有的对话页，保留滚动和展开位置。从待办直达子 Agent 时，返回用父页替换详情。
  /// 分栏时从左栏打开的，右栏只留这一个对话。
  static void open(BuildContext context, Computer computer, Session session, {String? title, bool replace = false}) {
    final below = _opened(computer, session.id);
    final shell = AppShell.of(context);
    final navigator = shell.navigator;
    if (below != null) {
      final target = ModalRoute.of(below.context);
      return navigator.popUntil((route) => route == target);
    }
    final whole = shell.replaces(context);
    final route = ShellRoute(SessionPage(computer, session, title: title), instant: whole && shell.split);
    // 单列时返回或被别的页面换掉都算离开，盖在下面不算。分栏时由外壳判断。没看到内容的不算看过。
    route.popped.then((_) {
      if (!shell.split && computer.conversation(session.id).timeline != null) computer.leave(session.id);
    });
    if (whole) {
      navigator.pushAndRemoveUntil(route, (route) => route is ShellRoute && route.page is HomePage);
    } else if (replace) {
      navigator.pushReplacement(route);
    } else {
      navigator.push(route);
    }
  }

  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> {
  /// 现在开着的各页，包括退场动画还没放完的。
  static final _all = <_SessionPageState>{};

  late final Conversation _conversation = widget.computer.conversation(widget.session.id);
  final _timeline = GlobalKey<TimelineViewState>();
  late final _changes = Listenable.merge([_conversation, widget.computer]);
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _all.add(this);
    _conversation.open(offline: widget.computer.status != ConnectionStatus.open);
    _changes.addListener(_checkSeen);
    _lifecycle = AppLifecycleListener(onResume: _checkSeen);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 盖在上面的页面关掉后再看一次。
    if (_onTop) _checkSeen();
  }

  bool get _onTop => ModalRoute.of(context)!.isCurrent && !AppShell.coveredOf(context);

  @override
  void dispose() {
    _all.remove(this);
    _lifecycle.dispose();
    _changes.removeListener(_checkSeen);
    _conversation.close();
    super.dispose();
  }

  /// 排版后再看，新内容可能把末尾推出画面。
  void _checkSeen() => SchedulerBinding.instance
    ..addPostFrameCallback((_) => _markSeen())
    ..ensureVisualUpdate();

  /// App 在前台、这一页在最上面、内容正好到摘要说的这一步，而且停在末尾，才算看过这个结果。
  void _markSeen() {
    if (!mounted || !_onTop) return;
    final appState = WidgetsBinding.instance.lifecycleState;
    if (appState != null && appState != AppLifecycleState.resumed) return;
    final activity = widget.computer.activityOf(widget.session.id);
    if (activity == null || !(_conversation.timeline?.matches(activity) ?? false)) return;
    if (!(_timeline.currentState?.atEnd ?? false)) return;
    if (activity.status == ExecutionStatus.completed && widget.computer.unseen(activity.sessionId)) {
      AppShell.of(context).reviewed(activity.sessionId);
    }
    widget.computer.markSeen(activity);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppShell.splitOf(context) ? Colors.transparent : null,
    body: Wall(
      shown: !AppShell.splitOf(context),
      child: Builder(
        builder: (context) {
          final header = MediaQuery.paddingOf(context).top + 6 + _Header.heightOf(context);
          return Stack(
            children: [
              Column(
                children: [
                  Expanded(child: _content(header + 4)),
                  ListenableBuilder(
                    listenable: Listenable.merge([_conversation, _conversation.batch, ...widget.computer.all()]),
                    builder: (context, _) => _bottom(context),
                  ),
                ],
              ),
              Positioned(
                top: MediaQuery.paddingOf(context).top + 6,
                left: 10,
                right: 10,
                child: ListenableBuilder(
                  listenable: _changes,
                  builder: (_, _) => _Header(widget.computer, widget.session, _conversation, title: widget.title),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );

  Widget _content(double inset) => SessionScope(
    widget.computer,
    widget.session,
    _conversation,
    child: ListenableBuilder(
      listenable: _conversation,
      builder: (_, _) => switch (_conversation.timeline) {
        null => const Center(child: CircularProgressIndicator()),
        final timeline => NotificationListener<Notification>(
          onNotification: (notification) {
            if (notification is ScrollEndNotification || notification is ScrollMetricsNotification) _checkSeen();
            return false;
          },
          child: TimelineView(
            timeline,
            key: _timeline,
            inset: inset,
            asked: _conversation.batchLocked ? null : timeline.openBatch,
            older: _conversation.older,
            loadOlder: _conversation.loadOlder,
          ),
        ),
      },
    ),
  );

  /// 输入栏，上面可以有连接或发送出的问题。
  Widget _bottom(BuildContext context) => Padding(
    // 键盘收起时底部是系统的横条，可以贴近一些。
    padding: EdgeInsets.fromLTRB(10, 0, 10, max(8, MediaQuery.paddingOf(context).bottom - 4)),
    child: Column(
      spacing: 6,
      children: [
        if (widget.computer.status != ConnectionStatus.open) CardBox(child: ConnectionNotice(widget.computer)),
        if (_conversation.interrupted || _conversation.failure != null) CardBox(child: SendNotice(_conversation)),
        if (widget.computer._parent(widget.session) case final parent?)
          CardBox(
            child: Padding(
              padding: const EdgeInsets.only(left: 12, right: 4),
              child: Row(
                spacing: 8,
                children: [
                  HarnessMark(widget.computer._harness(widget.session)),
                  Expanded(
                    child: Text(
                      Strings.of(context).subagentReadOnly(widget.computer._parentName(context, parent)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.sizes.ui(context.colors.textSecondary),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => SessionPage.open(context, widget.computer, parent, replace: true),
                    icon: LineIcon(LineIcons.arrowLeft, size: context.sizes.icon),
                    label: Text(Strings.of(context).back),
                  ),
                ],
              ),
            ),
          )
        else if (!widget.session.readOnly)
          _Composer(
            widget.computer,
            _conversation,
            online: widget.computer._usable,
            steers: widget.computer._steers(widget.session),
            onSend: () {
              _timeline.currentState?.follow();
              _conversation.send();
            },
          ),
      ],
    ),
  );
}

/// 悬浮在消息上的返回按钮和标题。Agent 有计划时第二行改写进度，点开看全部步骤。
class _Header extends StatelessWidget {
  const _Header(this.computer, this.session, this.conversation, {required this.title});

  final Computer computer;
  final Session session;
  final Conversation conversation;
  final String? title;

  /// 顶栏只有两行高，系统字号更大时只放大到这里。
  static const _maxScale = 1.3;

  static double heightOf(BuildContext context) {
    final sizes = context.sizes;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: _maxScale);
    final lines = [sizes.title(Colors.black), sizes.meta(Colors.black)];
    return max(46, lines.fold(6, (sum, style) => sum + scaler.scale(style.fontSize!) * style.height!));
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final session = computer._latest(this.session);
    final project = computer._projectOf(session);
    final parent = computer._parent(session);
    final title = session.kind == SessionKind.subagent
        ? this.title ?? session.title ?? strings.subagentName
        : session.title ?? this.title ?? strings.untitledTask;
    final where = project == null
        ? Text(computer.host.name)
        : WhereLine(project: project.name, branch: computer.branchOf(session), computer: computer);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: _maxScale,
      child: Row(
        spacing: 8,
        children: [
          if (AppShell.backOf(context))
            CardBox(
              radius: TenonRadius.full,
              child: IconButton(
                onPressed: () => Navigator.pop(context),
                tooltip: strings.back,
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(44),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: LineIcon(LineIcons.caretLeft, size: context.sizes.iconToolbar, color: colors.textPrimary),
              ),
            ),
          Expanded(
            child: CardBox(
              child: PlanTap(
                conversation,
                where: where,
                builder: (context, plan) => Container(
                  height: heightOf(context),
                  padding: const EdgeInsets.fromLTRB(7, 0, 16, 0),
                  child: Row(
                    spacing: 10,
                    children: [
                      TaskFace(
                        computer,
                        session,
                        project: project,
                        harness: session.remote == null ? computer.harnesses[session.runtimeId] : null,
                        isAgent: computer._isAgent(session),
                        size: 36,
                      ),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (parent != null) ...[
                                  Flexible(
                                    child: InkWell(
                                      onTap: () => SessionPage.open(context, computer, parent, replace: true),
                                      child: Text(
                                        computer._parentName(context, parent),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: context.sizes.ui(colors.textSecondary),
                                      ),
                                    ),
                                  ),
                                  LineIcon(LineIcons.caretRight, size: context.sizes.icon, color: colors.textTertiary),
                                ],
                                Flexible(
                                  child: Text(
                                    title.isEmpty ? strings.untitledTask : title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.sizes.title(colors.textPrimary),
                                  ),
                                ),
                              ],
                            ),
                            DefaultTextStyle.merge(
                              style: context.sizes.meta(colors.textSecondary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              child: plan ?? where,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (computer._isAgent(session)) DomoTasksButton(computer, session),
        ],
      ),
    );
  }
}

extension on Computer {
  /// 已连上，而且版本够新，取得到会话内容。
  bool get _usable => status == ConnectionStatus.open && !outdated;

  /// 标题可能在打开后才生成，取列表里最新的。
  Session _latest(Session session) => sessions?.where((item) => item.id == session.id).firstOrNull ?? session;

  Session? _parent(Session session) => session.parentSessionId == null
      ? null
      : sessions?.where((item) => item.id == session.parentSessionId).firstOrNull;

  String _parentName(BuildContext context, Session parent) {
    final strings = Strings.of(context);
    return SessionPage._opened(this, parent.id)?.widget.title ??
        parent.title ??
        (parent.kind == SessionKind.subagent ? strings.subagentName : strings.untitledTask);
  }

  String? _harness(Session session) {
    final Session(:remote, :runtimeId) = _latest(session);
    final host = remote == null ? this : peer(remote.peerId);
    return host?.harnesses[runtimeId];
  }

  /// 是 Domo，解绑后还带着话题的也算。
  bool _isAgent(Session session) =>
      coordinates(session) || (sessions?.any((item) => item.topicOf == session.id) ?? false);

  /// Agent 能不能插话。镜像对话的 Agent 在另一台电脑上。还没读到它的能力时先当作能。
  bool _steers(Session session) {
    final Session(:remote, :runtimeId) = _latest(session);
    final host = remote == null ? this : peer(remote.peerId);
    return host?.runtimes.where((item) => item.id == runtimeId).firstOrNull?.capabilities.steer ?? true;
  }

  Project? _projectOf(Session session) =>
      projects.where((item) => item.id == session.projectId && item.kind != ProjectKind.scratch).firstOrNull;
}

/// 给里面的卡片提供会话信息。电脑版本太旧，或断线而手里没有内容时，只显示原因。
class SessionScope extends StatelessWidget {
  const SessionScope(this.computer, this.session, this.conversation, {super.key, required this.child});

  final Computer computer;
  final Session session;
  final Conversation conversation;
  final Widget child;

  String? get harness => computer._harness(session);

  static SessionScope of(BuildContext context) => context.findAncestorWidgetOfExactType<SessionScope>()!;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([computer, conversation]),
    builder: (context, child) => RequestScope(
      conversation: conversation,
      online: computer._usable,
      live: conversation.live,
      where: _where(Strings.of(context)),
      nameOf: computer.nameOf,
      directory: _directory(),
      child: computer.outdated
          ? _Message(Strings.of(context).pagingUpgrade(computer.host.name))
          : !computer._usable && conversation.timeline == null
          ? _Message(Strings.of(context).openOffline)
          : child!,
    ),
    child: child,
  );

  /// 在另一台电脑上执行时，项目登记的路径对不上。
  String? _directory() {
    final session = computer._latest(this.session);
    return session.workspace?.path ?? (session.remote == null ? computer._projectOf(session)?.path : null);
  }

  /// 审批的内容在哪里执行。会话可以在这台电脑上，执行在另一台。
  String _where(Strings strings) {
    final session = computer._latest(this.session);
    final name = switch (session.remote) {
      null => computer.host.name,
      final remote => computer.nameOf(remote.peerId) ?? strings.otherComputer,
    };
    return switch (computer._projectOf(session)) {
      null => strings.approvalWhereComputer(name),
      final project => strings.approvalWhere(name, project.name),
    };
  }
}

/// 没有内容可显示时的说明。
class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: CardBox(
        padding: const EdgeInsets.all(16),
        child: Text(text, textAlign: TextAlign.center, style: context.sizes.ui(context.colors.textSecondary)),
      ),
    ),
  );
}

class _Composer extends StatelessWidget {
  const _Composer(this.computer, this.conversation, {required this.online, required this.steers, required this.onSend});

  final Computer computer;
  final Conversation conversation;
  final bool online;
  final bool steers;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Conversation(:running, :stopping, :sending, :timeline, :draft) = conversation;
    // 不支持插话时先写着，这一轮结束后再发。
    final wait = running && !steers;
    // 运行中没写字时只需要停止。
    bool shown() => !running || sending || draft.text.isNotEmpty;
    VoidCallback? send() => shown() && online && !wait && conversation.canSend ? onSend : null;
    return MentionField(
      computer,
      draft,
      // 等结果时不能改，否则分不清哪些已经发出。
      enabled: !sending,
      onSend: send,
      // 输入框和按钮都嵌在托盘里。
      builder: (focus, button) => CardBox(
        radius: TenonRadius.xl,
        padding: const EdgeInsets.all(SpaceTokens.space4),
        color: colors.image == null ? colors['surface.tray'] : colors.glass,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 4,
          children: [
            Expanded(
              child: CardBox(
                lift: false,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: TextField(
                          controller: draft,
                          focusNode: focus,
                          readOnly: sending,
                          minLines: 1,
                          maxLines: 5,
                          style: context.sizes.body(sending ? colors.textTertiary : colors.textPrimary),
                          decoration: InputDecoration(
                            hintText: !online
                                ? strings.inputHintOffline
                                : timeline?.openBatch != null
                                ? strings.inputHintBatch
                                : wait
                                ? strings.inputHintWait
                                : running
                                ? strings.inputHintRunning
                                : strings.inputHint,
                            hintStyle: TextStyle(color: colors.textTertiary),
                            hintMaxLines: 1,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                    ),
                    ?button,
                  ],
                ),
              ),
            ),
            if (running)
              _RoundAction(
                label: strings.stop,
                color: colors.textPrimary,
                iconColor: colors.raised,
                onPressed: online && !stopping ? conversation.stop : null,
                child: stopping && online ? const Spinner() : const LineIcon(LineIcons.stop, size: 20, filled: true),
              ),
            if (shown())
              _RoundAction(
                label: running && steers ? strings.steer : strings.send,
                color: colors.accent,
                iconColor: colors.accentText,
                onPressed: send(),
                // 断线时没在发送，连上后才核对。
                child: sending && online ? const Spinner() : const LineIcon(LineIcons.arrowUp, size: 20),
              ),
          ],
        ),
      ),
    );
  }
}

/// 输入栏旁边的圆按钮，不能点时是卡片底色。
class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.label,
    required this.color,
    required this.iconColor,
    required this.onPressed,
    required this.child,
  });

  final String label;
  final Color color;
  final Color iconColor;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: context.colors.shadow1),
    child: IconButton(
      onPressed: onPressed,
      tooltip: label,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(44),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: color,
        foregroundColor: iconColor,
        disabledBackgroundColor: context.colors.raised,
        disabledForegroundColor: context.colors.textTertiary,
      ),
      icon: child,
    ),
  );
}

/// 发送的结果还不确定，或者没有成功。
class SendNotice extends StatelessWidget {
  const SendNotice(this.conversation, {super.key});

  final Conversation conversation;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Conversation(:interrupted, :failure) = conversation;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: interrupted ? colors.waitingSurface : colors.errorSurface,
          borderRadius: TenonRadius.md,
        ),
        child: Text(
          interrupted ? strings.sendInterrupted : _describe(strings, failure!),
          style: context.sizes.meta(colors.textPrimary),
        ),
      ),
    );
  }

  static String _describe(Strings strings, ActionFailure failure) {
    if (failure.unconfirmed) return strings.sendUnconfirmed;
    final reason = switch (failure.error!) {
      // 正在回复的这一轮没有派活的工具，中途加不上。
      CommandError(code: 'TurnBusy') when failure.mentions => strings.reasonMentionBusy,
      CommandError(code: 'NotFound') when failure.mentions => strings.reasonMentionGone,
      UnsupportedCapability(capability: Capability.sessionMcp) when failure.mentions =>
        strings.reasonMentionUnsupported,
      CommandError(code: 'TurnBusy' || 'SessionBusy') => strings.reasonBusy,
      CommandError(code: 'TurnNotActive') => strings.reasonTurnEnded,
      CommandError(code: 'FrameTooLarge') => strings.reasonTooLong,
      CommandError(code: 'NotPending') => strings.reasonBatchTaken,
      CommandError(code: 'PeerUnsupported') => strings.batchUpgrade,
      UnsupportedCapability(capability: Capability.steer) => strings.reasonNoSteer,
      final error => RequestFailed(error).toString(),
    };
    return failure.stopping ? strings.stopFailed(reason) : strings.sendFailed(reason);
  }
}
