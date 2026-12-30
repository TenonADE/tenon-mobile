import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/needs_you.dart';
import 'agent_picker.dart';
import 'app_shell.dart';
import 'card.dart';
import 'composer.dart';
import 'connection_notice.dart';
import 'domo_page.dart';
import 'domo_tasks_page.dart';
import 'feedback_page.dart';
import 'files_page.dart';
import 'harness_mark.dart';
import 'home_page.dart';
import 'inside_rows.dart';
import 'line_icon.dart';
import 'needs_you_row.dart';
import 'plan_steps.dart';
import 'request_rows.dart';
import 'session_links.dart';
import 'tall_row.dart';
import 'theme.dart';
import 'timeline_view.dart';
import 'wall.dart';

/// 一个任务的对话。
class SessionPage extends StatefulWidget {
  const SessionPage(this.computer, this.session, {super.key, this.title, this.found});

  final Computer computer;
  final Session session;

  /// 原生子 Agent 使用卡片里的名称或摘要，其余对话用它补充缺失的标题。
  final String? title;

  /// 从搜索打开时要停在的消息。
  final MessageMatch? found;

  static _SessionPageState? _opened(Computer computer, String id) => _SessionPageState._all
      .where(
        (page) =>
            page.widget.computer == computer && page.widget.session.id == id && ModalRoute.of(page.context)!.isActive,
      )
      .firstOrNull;

  static void revealStep(BuildContext context, String id) =>
      context.findAncestorStateOfType<_SessionPageState>()!._find(null, stepId: id);

  /// 回到已有的对话页，保留滚动和展开位置。从待办直达子 Agent 时，返回用父页替换详情。
  /// 分栏时从左栏打开的，右栏只留这一个对话。给了 [found] 时停在那条消息上。
  static void open(
    BuildContext context,
    Computer computer,
    Session session, {
    String? title,
    MessageMatch? found,
    bool replace = false,
  }) {
    final below = _opened(computer, session.id);
    final shell = AppShell.of(context);
    final navigator = shell.navigator;
    if (below != null) {
      final target = ModalRoute.of(below.context);
      navigator.popUntil((route) => route == target);
      if (found != null) below._find(found);
      return;
    }
    final whole = shell.replaces(context);
    final route = ShellRoute(
      SessionPage(computer, session, title: title, found: found),
      instant: whole && shell.split,
    );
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

  /// 用页面接结果，发起操作的回复可能已经滚出屏幕。
  static Future<void> branch(BuildContext context, Command command) async {
    final page = context.findAncestorStateOfType<_SessionPageState>()!;
    if (!page._onTop) return;
    final SessionPage(:computer, :session) = page.widget;
    try {
      final created = await computer.branch(session.id, command);
      if (created == null || !page.mounted || !page._onTop) return;
      open(page.context, computer, created, replace: command is OpenTopic && command.archivePrevious == true);
    } on Exception catch (error) {
      if (!page.mounted || !page._onTop) return;
      final s = Strings.of(page.context);
      final topic = command is OpenTopic;
      final reason = switch (error) {
        RequestFailed(error: CommandError(code: 'SessionBusy')) => topic ? s.topicBusy : s.reasonBusy,
        RequestFailed(error: CommandError(:final message)) => message,
        _ => '$error',
      };
      ScaffoldMessenger.of(page.context)
          .showSnackBar(SnackBar(content: Text('${topic ? s.topicOpenFailed : s.branchFailed} · $reason')));
    }
  }

  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> {
  /// 现在开着的各页，包括退场动画还没放完的。
  static final _all = <_SessionPageState>{};

  late final Conversation _conversation = widget.computer.conversation(widget.session.id);
  var _timeline = GlobalKey<TimelineViewState>();
  late final _changes = Listenable.merge([_conversation, widget.computer]);
  late final InsideNeeds _inside;
  late final AppLifecycleListener _lifecycle;

  late MessageMatch? _found = widget.found;
  String? _stepId;

  @override
  void initState() {
    super.initState();
    _all.add(this);
    _conversation.open(opened: widget.session, offline: widget.computer.status != ConnectionStatus.open);
    _inside = InsideNeeds(AppShell.of(context).widget.computers, widget.computer.all, widget.session.id);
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
    _inside.dispose();
    _conversation.close(page: true);
    super.dispose();
  }

  void _find(MessageMatch? found, {String? stepId}) => setState(() {
    _stepId = stepId;
    _found = found;
    _timeline = GlobalKey();
  });

  /// 排版后再看，新内容可能把末尾推出画面。
  void _checkSeen() => SchedulerBinding.instance
    ..addPostFrameCallback((_) => _markSeen())
    ..ensureVisualUpdate();

  // 同一页已经看过的结果，撤销已读或别的设备回退时不再自动写回。
  (ExecutionStatus?, int?, int?)? _seen;

  /// App 在前台、这一页在最上面、内容正好到摘要说的这一步，而且停在末尾，才算看过这个结果。
  Future<void> _markSeen() async {
    if (!mounted || !_onTop || widget.computer.cached(UpdateGroupList.sessions)) return;
    final appState = WidgetsBinding.instance.lifecycleState;
    if (appState != null && appState != AppLifecycleState.resumed) return;
    final activity = widget.computer.activityOf(widget.session.id);
    if (activity == null || !(_conversation.timeline?.matches(activity) ?? false)) return;
    if (!(_timeline.currentState?.atEnd ?? false)) return;
    final result = (activity.status, activity.updatedAt, activity.endedSeq);
    if (result == _seen) return;
    final review = activity.status == ExecutionStatus.completed && widget.computer.unseen(activity.sessionId);
    if (!await widget.computer.markSeen(activity) || !mounted) return;
    _seen = result;
    if (review) AppShell.of(context).reviewed(activity.sessionId);
  }

  @override
  Widget build(BuildContext context) {
    // 平板接外接键盘时底部只有一条快捷栏，不算打开键盘。
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final typing = keyboard > 100;
    final cramped = MediaQuery.sizeOf(context).height - keyboard < 240;
    return Scaffold(
      backgroundColor: AppShell.splitOf(context) ? Colors.transparent : null,
      body: Wall(
        chat: true,
        shown: !AppShell.splitOf(context),
        child: Builder(
          builder: (context) {
            final cards = context.colors.replyCards;
            final top = MediaQuery.paddingOf(context).top;
            final header = top + 6 + _Header.heightOf(context);
            return Stack(
              children: [
                Column(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(top: cards ? 0 : header + 4),
                        child: _content(cards ? header + 4 : 0),
                      ),
                    ),
                    ListenableBuilder(
                      listenable: Listenable.merge([_conversation, _conversation.batch, ...widget.computer.all()]),
                      builder: (context, _) => _bottom(context, typing: typing, cramped: cramped),
                    ),
                  ],
                ),
                Positioned(
                  top: top,
                  left: 0,
                  right: 0,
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
  }

  Widget _content(double inset) => SessionScope(
    widget.computer,
    widget.session,
    _conversation,
    child: ListenableBuilder(
      listenable: Listenable.merge([_conversation, _inside]),
      builder: (context, _) => switch (_conversation.displayTimeline) {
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
            found: _found,
            stepId: _stepId,
            inside: insideRows(context, _inside),
            older: _conversation.older,
            loadOlder: _conversation.timeline == null ? null : _conversation.loadOlder,
          ),
        ),
      },
    ),
  );

  /// 输入栏，上面可以有连接或发送出的问题。
  Widget _bottom(BuildContext context, {required bool typing, required bool cramped}) => Padding(
    // 键盘收起时底部是系统的横条，可以贴近一些。
    padding: EdgeInsets.symmetric(horizontal: context.chatInset(MediaQuery.sizeOf(context).width))
        .copyWith(bottom: max(8, MediaQuery.paddingOf(context).bottom - 4)),
    child: Column(
      spacing: 6,
      children: [
        if (widget.computer.showOffline) CardBox(child: ConnectionNotice(widget.computer, page: 'chat')),
        if (_conversation.interrupted && !widget.computer.buffering || _conversation.failure != null)
          CardBox(
            child: SendNotice(
              _conversation,
              computer: widget.computer,
              harness: widget.computer._harness(widget.session),
              page: 'chat',
            ),
          ),
        // 手里还有上次的内容，但接不上之后的更新。
        if (widget.computer.usable && _conversation.loadFailure != null && _conversation.displayTimeline != null)
          CardBox(padding: const EdgeInsets.all(12), child: _LoadFailed(_conversation)),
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
          ChatComposer(
            widget.computer,
            _conversation,
            session: widget.computer._latest(widget.session),
            runtime: widget.computer._runtime(widget.session),
            typing: typing,
            cramped: cramped,
            onSend: () {
              _timeline.currentState?.follow();
              _conversation.send(
                open: (target) {
                  if (mounted && _onTop) SessionPage.open(context, widget.computer, target);
                },
              );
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
    final topicOf = session.topicOf;
    final parent = topicOf == null ? computer._parent(session) : computer.find(topicOf, on: computer)?.session;
    final isAgent = computer._isAgent(session);
    final title = session.kind == SessionKind.subagent
        ? this.title ?? session.title ?? strings.subagentName
        : session.title ?? this.title ?? (session.topicOf == null ? strings.untitledTask : strings.mentionNewTopic);
    final where = project == null
        ? Text(computer.host.name)
        : WhereLine(project: project.name, branch: computer.branchOf(session), computer: computer);
    final back = AppShell.backOf(context);
    final bar = Row(
      children: [
        if (back) ...[
          IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: strings.back,
            style: IconButton.styleFrom(
              fixedSize: const Size.square(44),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: LineIcon(LineIcons.caretLeft, size: context.sizes.iconToolbar, color: colors.textPrimary),
          ),
          NeedsElsewhere(session.id),
        ],
        Expanded(
          child: PlanTap(
            conversation,
            where: where,
            builder: (context, plan) => Container(
              height: heightOf(context),
              padding: EdgeInsets.only(left: back ? 0 : 12, right: 4),
              child: Row(
                spacing: 8,
                children: [
                  TaskFace(
                    computer,
                    session,
                    project: project,
                    harness: session.remote == null ? computer.harnesses[session.runtimeId] : null,
                    isAgent: isAgent,
                    size: 36,
                  ),
                  if (parent != null || topicOf != null)
                    Flexible(
                      child: InkWell(
                        onTap: () => topicOf == null
                            ? SessionPage.open(context, computer, parent!, replace: true)
                            : SessionLink.open(context, computer, topicOf, parent),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  parent == null ? 'Domo' : computer._parentName(context, parent),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.sizes.ui(colors.textSecondary),
                                ),
                              ),
                              LineIcon(LineIcons.caretRight, size: context.sizes.icon, color: colors.textTertiary),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: Tooltip(
                      message: title,
                      triggerMode: plan == null ? TooltipTriggerMode.tap : TooltipTriggerMode.longPress,
                      excludeFromSemantics: true,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title.isEmpty ? strings.untitledTask : title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.sizes.title(colors.textPrimary),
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
                  ),
                ],
              ),
            ),
          ),
        ),
        if (isAgent) DomoTasksButton(computer, session),
        SessionPanelMenu(
          computer,
          session,
          settings: isAgent ? () => AppShell.open(context, DomoPage(computer, session: session)) : null,
        ),
      ],
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: _maxScale,
      child: colors.replyCards
          ? Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
              child: CardBox(blur: true, child: bar),
            )
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              foregroundDecoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: colors.borderSubtle)),
              ),
              child: bar,
            ),
    );
  }
}

extension on Computer {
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
    return agent(runtimeId, remote)?.harness ?? (remote == null ? harnesses[runtimeId] : null);
  }

  /// 是 Domo，解绑后还带着话题的也算。
  bool _isAgent(Session session) =>
      coordinates(session) || (sessions?.any((item) => item.topicOf == session.id) ?? false);

  /// 对话用的 Agent 也可能只在项目电脑的远端目录里。
  Runtime? _runtime(Session session) {
    final Session(:remote, :runtimeId) = _latest(session);
    return agent(runtimeId, remote);
  }

  Project? _projectOf(Session session) =>
      projects.where((item) => item.id == session.projectId && item.kind != ProjectKind.scratch).firstOrNull;
}

/// 给里面的卡片提供会话信息。电脑版本太旧、断线而手里没有内容，或没读到内容时，只显示原因。
class SessionScope extends StatelessWidget {
  const SessionScope(this.computer, this.session, this.conversation, {super.key, this.source, required this.child});

  final Computer computer;
  final Session session;
  final Conversation conversation;

  /// 见 [RequestScope.source]。
  final RequestSource? source;
  final Widget child;

  String? get harness => computer._harness(session);

  static SessionScope? maybeOf(BuildContext context) => context.findAncestorWidgetOfExactType<SessionScope>();

  static SessionScope of(BuildContext context) => maybeOf(context)!;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([computer, conversation]),
    builder: (context, child) => RequestScope(
      conversation: conversation,
      online: computer.usable && conversation.timeline != null,
      buffering: computer.buffering,
      live: conversation.showLive,
      where: _where(Strings.of(context)),
      nameOf: computer.nameOf,
      directory: _directory(),
      source: source,
      child: computer.outdated
          ? _Message.text(context, Strings.of(context).pagingUpgrade(computer.host.name), source: source)
          : conversation.displayTimeline != null
          ? child!
          : computer.showOffline
          ? _Message.text(context, Strings.of(context).openOffline, source: source)
          : conversation.loadFailure != null
          ? _Message(_LoadFailed(conversation), source: source)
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
      final remote => computer.remoteName(remote.peerId) ?? strings.otherComputer,
    };
    return switch (computer._projectOf(session)) {
      null => strings.approvalWhereComputer(name),
      final project => strings.approvalWhere(name, project.name),
    };
  }
}

/// 没有内容可显示时的说明。
class _Message extends StatelessWidget {
  const _Message(this.child, {this.source});

  _Message.text(BuildContext context, String text, {this.source})
    : child = Text(text, textAlign: TextAlign.center, style: context.sizes.ui(context.colors.textSecondary));

  final Widget child;
  final RequestSource? source;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.all(source == null ? 32 : 0),
      child: CardBox(
        padding: EdgeInsets.fromLTRB(16, source == null ? 16 : 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [if (source case final source?) SourceLine(source), child],
        ),
      ),
    ),
  );
}

/// 对话没读到：写明原因，可以重试。
class _LoadFailed extends StatelessWidget {
  const _LoadFailed(this.conversation);

  final Conversation conversation;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final reason = switch (conversation.loadFailure!) {
      RequestFailed(error: CommandError(code: 'SessionNotFound')) => strings.taskGone,
      final failure => '$failure',
    };
    return Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              LineIcon(LineIcons.warningCircle, size: context.sizes.icon, color: colors.error),
              Flexible(
                child: Text(
                  strings.chatLoadFailed,
                  style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                ),
              ),
            ],
          ),
          Text(reason, textAlign: TextAlign.center, style: context.sizes.meta(colors.textSecondary)),
          TextButton(onPressed: conversation.reload, child: Text(strings.retry)),
        ],
      ),
    );
  }
}

/// 发送的结果还不确定，或者没有成功。
class SendNotice extends StatelessWidget {
  const SendNotice(this.conversation, {super.key, this.computer, this.harness, this.page});

  final Conversation conversation;
  final Computer? computer;
  final String? harness;
  final String? page;

  static String? _errorCode(ActionFailure? failure) {
    if (failure == null) return null;
    if (failure.unconfirmed) return 'send_unconfirmed';
    return switch (failure.error) {
      CommandError(:final code) => code,
      UnsupportedCapability(:final capability) => capability.value,
      null => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Conversation(:interrupted, :failure) = conversation;
    final errorCode = interrupted ? null : _errorCode(failure);
    final canFeedback = errorCode != null && AppShell.maybeOf(context) != null;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(12, 8, canFeedback ? 4 : 12, 8),
        decoration: BoxDecoration(
          color: interrupted ? colors.waitingSurface : colors.errorSurface,
          borderRadius: TenonRadius.md,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: 8,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    conversation.interrupted && conversation.switching
                        ? strings.handoffWait
                        : conversation.uncheckable
                        ? strings.sendUnchecked
                        : interrupted
                        ? strings.sendInterrupted
                        : _describe(strings, failure!),
                    style: context.sizes.meta(colors.textPrimary),
                  ),
                  if (conversation.uncheckable)
                    TextButton(
                      onPressed: conversation.stopWaiting,
                      style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: EdgeInsets.zero),
                      child: Text(strings.stopWaiting),
                    ),
                ],
              ),
            ),
            if (canFeedback)
              TextButton(
                onPressed: () => FeedbackPage.open(
                  context,
                  computer: computer,
                  page: page ?? 'chat',
                  errorCode: errorCode,
                  harness: harness,
                ),
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(strings.feedback, style: context.sizes.meta(colors.link, weight: FontWeight.w600)),
              ),
          ],
        ),
      ),
    );
  }

  static String _describe(Strings strings, ActionFailure failure) {
    if (failure.resource case final issue?) return resourceMessage(strings, issue);
    if (failure.storage) return strings.queueStorage;
    if (failure.queued) return strings.queueSteerFailed;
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
      CommandError(code: 'AttachmentNotFound') => strings.reasonAttachmentGone,
      CommandError(code: 'NotPending') => strings.reasonBatchTaken,
      CommandError(code: 'PeerUnsupported', message: 'remoteRun') => strings.remoteOld,
      CommandError(code: 'PeerUnsupported') => strings.batchUpgrade,
      UnsupportedCapability(capability: Capability.steer) => strings.reasonNoSteer,
      final error => agentFailure(strings, error) ?? RequestFailed(error).toString(),
    };
    return failure.stopping ? strings.stopFailed(reason) : strings.sendFailed(reason);
  }
}
