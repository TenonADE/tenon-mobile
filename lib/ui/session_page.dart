import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import 'connection_notice.dart';
import 'item_rows.dart';
import 'request_rows.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// 一个任务的对话。
class SessionPage extends StatefulWidget {
  const SessionPage(this.computer, this.session, {super.key, this.title});

  final Computer computer;
  final Session session;

  /// 会话没有标题时显示。子助手的会话都没有标题，用交给它的任务。
  final String? title;

  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> {
  late final Conversation _conversation = widget.computer.conversation(widget.session.id);
  final _timeline = GlobalKey<TimelineViewState>();

  @override
  void initState() {
    super.initState();
    _conversation.open(offline: widget.computer.status != ConnectionStatus.open);
  }

  @override
  void dispose() {
    _conversation.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          ListenableBuilder(listenable: widget.computer, builder: (context, _) => _header(context)),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.computer,
              builder: (context, child) => RequestScope(
                conversation: _conversation,
                online: _online,
                where: _where(Strings.of(context)),
                nameOf: widget.computer.nameOf,
                child: widget.computer.outdated
                    ? _Message(Strings.of(context).pagingUpgrade(widget.computer.host.name))
                    : !_online && _conversation.timeline == null
                    ? _Message(Strings.of(context).openOffline)
                    : child!,
              ),
              child: ListenableBuilder(
                listenable: _conversation,
                builder: (_, _) => switch (_conversation.timeline) {
                  null => const Center(child: CircularProgressIndicator()),
                  final timeline => TimelineView(
                    timeline,
                    key: _timeline,
                    asked: _conversation.batchLocked ? null : timeline.openBatch,
                    older: _conversation.older,
                    loadOlder: _conversation.loadOlder,
                  ),
                },
              ),
            ),
          ),
          if (widget.session.readOnly)
            const SizedBox(height: 12)
          else
            ListenableBuilder(
              listenable: Listenable.merge([_conversation, _conversation.batch, widget.computer]),
              builder: (_, _) => _Composer(
                _conversation,
                online: _online,
                onSend: () {
                  _timeline.currentState?.follow();
                  _conversation.send();
                },
              ),
            ),
        ],
      ),
    ),
  );

  bool get _online => widget.computer.status == ConnectionStatus.open && !widget.computer.outdated;

  /// 标题可能在打开后才生成，取列表里最新的。
  Session get _session =>
      widget.computer.sessions?.where((item) => item.id == widget.session.id).firstOrNull ?? widget.session;

  Project? get _project => widget.computer.projects
      .where((item) => item.id == _session.projectId && item.kind != ProjectKind.scratch)
      .firstOrNull;

  /// 审批的内容在哪里执行。会话可以在这台电脑上，执行在另一台。
  String _where(Strings strings) {
    final computer = switch (_session.remote) {
      null => widget.computer.host.name,
      final remote => widget.computer.nameOf(remote.peerId) ?? strings.otherComputer,
    };
    return switch (_project) {
      null => strings.approvalWhereComputer(computer),
      final project => strings.approvalWhere(computer, project.name),
    };
  }

  Widget _header(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final computer = widget.computer;
    final session = _session;
    final project = _project;
    final title = session.title ?? widget.title ?? '';
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: strings.back,
                  icon: Icon(Icons.arrow_back, size: 20, color: colors.textSecondary),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title.isEmpty ? strings.untitledTask : title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: colors.textPrimary),
                      ),
                      Text(
                        [?project?.name, computer.host.name].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: colors.textTertiary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (computer.status != ConnectionStatus.open)
            Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: ConnectionNotice(computer)),
        ],
      ),
    );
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
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, height: 1.5, color: context.colors.textSecondary),
      ),
    ),
  );
}

class _Composer extends StatelessWidget {
  const _Composer(this.conversation, {required this.online, required this.onSend});

  final Conversation conversation;
  final bool online;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Conversation(:running, :stopping, :sending, :interrupted, :failure, :timeline, :draft) = conversation;
    final notice = interrupted
        ? strings.sendInterrupted
        : failure == null
        ? null
        : _describe(strings, failure);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        spacing: 6,
        children: [
          if (notice != null)
            Semantics(
              liveRegion: true,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: interrupted ? colors.waitingSurface : colors.errorSurface,
                  borderRadius: TenonRadius.xl,
                ),
                child: Text(notice, style: TextStyle(fontSize: 12.5, height: 1.4, color: colors.textPrimary)),
              ),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
            decoration: BoxDecoration(
              color: colors.raised,
              borderRadius: TenonRadius.xxl,
              border: Border.all(color: colors.borderDefault),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 4,
              children: [
                Expanded(
                  child: TextField(
                    controller: draft,
                    // 等结果时不能改，否则分不清哪些已经发出。
                    readOnly: sending,
                    minLines: 1,
                    maxLines: 5,
                    style: TextStyle(fontSize: 15, color: sending ? colors.textTertiary : colors.textPrimary),
                    decoration: InputDecoration(
                      hintText: !online
                          ? strings.inputHintOffline
                          : timeline?.openBatch != null
                          ? strings.inputHintBatch
                          : running
                          ? strings.inputHintRunning
                          : strings.inputHint,
                      hintStyle: TextStyle(color: colors.textTertiary),
                      border: InputBorder.none,
                    ),
                  ),
                ),
                if (running)
                  IconButton(
                    onPressed: online && !stopping ? conversation.stop : null,
                    tooltip: strings.stop,
                    color: colors.error,
                    icon: stopping ? const Spinner() : const Icon(Icons.stop_circle_outlined, size: 24),
                  ),
                ValueListenableBuilder(
                  valueListenable: draft,
                  builder: (_, _, _) => IconButton.filled(
                    onPressed: online && conversation.canSend ? onSend : null,
                    tooltip: running ? strings.steer : strings.send,
                    icon: sending ? const Spinner() : const Icon(Icons.arrow_upward, size: 20),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _describe(Strings strings, ActionFailure failure) {
    if (failure.unconfirmed) return strings.sendUnconfirmed;
    final reason = switch (failure.error!) {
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
