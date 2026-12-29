import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import 'avatar_set.dart';
import 'domo_avatar.dart';
import 'line_icon.dart';
import 'theme.dart';
import 'tokens.gen.dart';

typedef DomoDeleteImpact = ({int topics, int localTasks, int remoteTasks, int runningCount});

/// 统计删除指定 Domo 的本机级联范围（含已归档）、跨机任务数与进行中对话/后台命令数。
DomoDeleteImpact domoDeleteImpact(
  Computers computers,
  Computer computer,
  String domoId, {
  Iterable<Session> extraSessions = const [],
}) {
  // 按会话 ID 去重合并同机内存会话与已归档列表，优先保留内存里更新的会话对象。
  final byId = <String, Session>{
    for (final session in computer.sessions ?? const <Session>[]) session.id: session,
  };
  for (final session in extraSessions) {
    byId.putIfAbsent(session.id, () => session);
  }
  if (!byId.containsKey(domoId)) {
    return (topics: 0, localTasks: 0, remoteTasks: 0, runningCount: 0);
  }

  String? parentOf(Session session) =>
      session.parentSessionId ??
      session.topicOf ??
      (session.delegatedFrom?.peerId == null ? session.delegatedFrom?.sessionId : null);

  // 递归收集本机下属会话：Domo 主对话、话题、本机委派任务（含置顶和已归档）与原生子 Agent，不含 fork 出的独立对话。
  final localIds = <String>{domoId};
  var grew = true;
  while (grew) {
    grew = false;
    for (final session in byId.values) {
      if (localIds.contains(session.id)) continue;
      final parentId = parentOf(session);
      if (parentId != null && localIds.contains(parentId)) {
        localIds.add(session.id);
        grew = true;
      }
    }
  }

  bool isArchived(Session session) {
    if (session.archived == true) return true;
    final parentId = parentOf(session);
    final parent = parentId == null ? null : byId[parentId];
    return parent != null && isArchived(parent);
  }

  var topics = 0;
  var localTasks = 0;
  var runningCount = 0;
  final remoteChildIds = <String>{};
  final remoteKeys = <String>{};

  for (final id in localIds) {
    final session = byId[id];
    if (session == null) continue;
    if (session.topicOf == domoId) {
      topics++;
    } else if (id != domoId && session.kind != SessionKind.subagent) {
      localTasks++;
    }

    final chat = computer.openConversation(id);
    // 已归档会话不计入进行中数量。
    if (session.kind != SessionKind.subagent && !isArchived(session)) {
      final running =
          computer.activityOf(id)?.status == ExecutionStatus.running || (chat?.running ?? false) || (chat?.sending ?? false);
      if (running) runningCount++;
      final backgroundCount = session.backgroundTasks?.length ?? (session.background == true ? 1 : 0);
      runningCount += backgroundCount;
    }

    final items = chat?.timeline?.allItems ?? const <SessionItem>[];
    for (final item in items) {
      if (item is DelegationItem && item.delegation.targetPeerId != null) {
        final d = item.delegation;
        if (d.childSessionId != null) remoteChildIds.add(d.childSessionId!);
        remoteKeys.add('${d.targetPeerId}:${d.childSessionId ?? d.id}');
      }
    }
  }

  // 补充统计其他已连接电脑上由该 Domo 或其话题派出的跨机任务。
  for (final other in computers.all) {
    if (other == computer) continue;
    for (final session in other.sessions ?? const <Session>[]) {
      if (session.kind == SessionKind.subagent) continue;
      final from = session.delegatedFrom;
      if (from == null || from.peerId == null) continue;
      if (from.deviceId == computer.host.deviceId && localIds.contains(from.sessionId)) {
        if (remoteChildIds.add(session.id)) {
          remoteKeys.add('remote:${session.id}');
        }
      }
    }
  }

  return (topics: topics, localTasks: localTasks, remoteTasks: remoteKeys.length, runningCount: runningCount);
}

/// Domo 设置页底部的红色危险操作区。
class DeleteDomoSection extends StatelessWidget {
  const DeleteDomoSection({
    super.key,
    required this.computers,
    required this.computer,
    required this.session,
    required this.online,
    required this.onDeleted,
  });

  final Computers computers;
  final Computer computer;
  final Session session;
  final bool online;
  final VoidCallback onDeleted;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = context.colors;
    final name = session.title?.trim().isNotEmpty == true ? session.title!.trim() : s.untitledTask;
    final supported = computer.client.supports((f) => f.sessionDeletion);
    final disabled = !online || !supported;
    final disabledReason = !online ? s.domoDeleteOffline : (!supported ? s.domoDeleteOutdated : null);

    return Padding(
      padding: const EdgeInsets.fromLTRB(SpaceTokens.space16, SpaceTokens.space24, SpaceTokens.space16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: SpaceTokens.space4, bottom: SpaceTokens.space8),
            child: Text(s.domoDeleteTitle, style: context.sizes.meta(colors.error, weight: FontWeight.w500)),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.raised,
              borderRadius: TenonRadius.md,
              border: Border.all(color: colors.error.withValues(alpha: 0.35)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(SpaceTokens.space16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    spacing: SpaceTokens.space12,
                    children: [
                      Expanded(child: Text(s.domoDeleteDesc, style: context.sizes.meta(colors.textSecondary))),
                      OutlinedButton(
                        onPressed: disabled
                            ? null
                            : () => _openDialog(context, name),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.error,
                          side: BorderSide(color: (disabled ? colors.textTertiary : colors.error).withValues(alpha: 0.45)),
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          minimumSize: const Size(0, 34),
                        ),
                        child: Text(s.domoDeleteButton(name)),
                      ),
                    ],
                  ),
                  if (disabledReason != null) ...[
                    const SizedBox(height: SpaceTokens.space8),
                    Text(disabledReason, style: context.sizes.meta(colors.textTertiary)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openDialog(BuildContext context, String name) async {
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _DeleteDomoDialog(
        computers: computers,
        computer: computer,
        session: session,
        name: name,
      ),
    );
    if (deleted == true) onDeleted();
  }
}

class _DeleteDomoDialog extends StatefulWidget {
  const _DeleteDomoDialog({
    required this.computers,
    required this.computer,
    required this.session,
    required this.name,
  });

  final Computers computers;
  final Computer computer;
  final Session session;
  final String name;

  @override
  State<_DeleteDomoDialog> createState() => _DeleteDomoDialogState();
}

class _DeleteDomoDialogState extends State<_DeleteDomoDialog> {
  bool _confirmed = false;
  bool _busy = false;
  List<Session> _extraSessions = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadArchived());
  }

  /// 拉取该电脑含已归档会话的完整列表，确保弹窗实时统计已归档话题与本机任务。
  Future<void> _loadArchived() async {
    final computer = widget.computer;
    if (computer.status != ConnectionStatus.open || !computer.client.supports((f) => f.sessionManagement)) return;
    try {
      final result = await computer.client.request<ListSessionsResult>(const ListSessions(includeArchived: true));
      if (mounted) setState(() => _extraSessions = result.sessions);
    } on Exception {
      // 拉取失败时退回已有内存列表统计，不阻断删除。
    }
  }

  Future<void> _submit() async {
    if (!_confirmed || _busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final s = Strings.of(context);
    try {
      await widget.computer.deleteSession(widget.session.id);
      if (mounted) Navigator.of(context).pop(true);
    } on Exception catch (error) {
      if (mounted) setState(() => _busy = false);
      final reason = error is RequestFailed ? (error.error.message ?? '$error') : '$error';
      messenger.showSnackBar(SnackBar(content: Text(s.domoDeleteFailed(reason))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = context.colors;
    final sunken = colors['surface.sunken'];
    final impact = domoDeleteImpact(
      widget.computers,
      widget.computer,
      widget.session.id,
      extraSessions: _extraSessions,
    );

    final statsText = impact.topics > 0 && impact.localTasks > 0
        ? s.domoDeleteStatsBoth(impact.topics, impact.localTasks)
        : impact.topics > 0
        ? s.domoDeleteStatsTopics(impact.topics)
        : impact.localTasks > 0
        ? s.domoDeleteStatsTasks(impact.localTasks)
        : s.domoDeleteStatsNone;

    final removeItemsText = impact.topics > 0 && impact.localTasks > 0
        ? s.domoDeleteRemoveBoth(impact.topics, impact.localTasks)
        : impact.topics > 0
        ? s.domoDeleteRemoveTopics(impact.topics)
        : impact.localTasks > 0
        ? s.domoDeleteRemoveTasks(impact.localTasks)
        : null;

    return PopScope(
      canPop: !_busy,
      child: Dialog(
        insetPadding: const EdgeInsets.all(24),
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.domoDeleteTitle, style: context.sizes.title(colors.textPrimary)),
              const SizedBox(height: 6),
              Text(s.domoDeleteConfirmSubtitle, style: context.sizes.meta(colors.textSecondary)),
              const SizedBox(height: 14),

              // Domo 身份条
              DecoratedBox(
                decoration: BoxDecoration(
                  color: sunken,
                  borderRadius: TenonRadius.md,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    spacing: 12,
                    children: [
                      DomoAvatar(
                        widget.session.superAgentSettings?.avatar,
                        id: widget.session.id,
                        mood: AvatarMood.idle,
                        image: widget.computer.avatarOf(widget.session),
                        size: 36,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${widget.computer.host.name} · $statsText',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.sizes.meta(colors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // 进行中提示条
              if (impact.runningCount > 0) ...[
                const SizedBox(height: 10),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.waitingSurface,
                    borderRadius: TenonRadius.md,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: LineIcon(LineIcons.warning, size: 16, color: colors.waiting),
                        ),
                        Expanded(
                          child: Text(
                            s.domoDeleteRunningNotice(impact.runningCount),
                            style: context.sizes.meta(colors.waiting),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              // 红 / 灰两块对照
              const SizedBox(height: 10),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.errorSurface,
                  borderRadius: TenonRadius.md,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(s.domoDeleteWillRemove, style: context.sizes.meta(colors.error, weight: FontWeight.w600)),
                      Text('• ${s.domoDeleteRemoveCore}', style: context.sizes.meta(colors.textPrimary)),
                      if (removeItemsText != null)
                        Text('• $removeItemsText', style: context.sizes.meta(colors.textPrimary)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: sunken,
                  borderRadius: TenonRadius.md,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(s.domoDeleteWillKeep, style: context.sizes.meta(colors.textSecondary, weight: FontWeight.w600)),
                      Text('• ${s.domoDeleteKeepNative}', style: context.sizes.meta(colors.textSecondary)),
                      Text(
                        '• ${impact.remoteTasks > 0 ? s.domoDeleteKeepCodeAndRemote(impact.remoteTasks) : s.domoDeleteKeepCode}',
                        style: context.sizes.meta(colors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),

              // 必选复选框
              const SizedBox(height: 10),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _busy ? null : () => setState(() => _confirmed = !_confirmed),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: Checkbox(
                          value: _confirmed,
                          onChanged: _busy ? null : (value) => setState(() => _confirmed = value ?? false),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(s.domoDeleteAck(widget.name), style: context.sizes.meta(colors.textPrimary)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 14),
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy ? null : () => Navigator.of(context).pop(false),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        backgroundColor: colors.field,
                        foregroundColor: colors.textPrimary,
                      ),
                      child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
                    ),
                  ),
                  Expanded(
                    child: FilledButton(
                      onPressed: _confirmed && !_busy ? _submit : null,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        backgroundColor: colors.errorSolid,
                        foregroundColor: Colors.white,
                      ),
                      child: Text(_busy ? s.domoDeleting : s.domoDeleteAction),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
