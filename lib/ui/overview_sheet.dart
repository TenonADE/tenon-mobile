import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/model_config.dart';
import '../state/session_panel.dart';
import '../state/tasks.dart';
import '../state/timeline.dart';
import '../state/usage.dart';
import 'changes_card.dart';
import 'choose.dart';
import 'delegation_brief.dart';
import 'domo_projects.dart';
import 'domo_tasks_page.dart';
import 'files_page.dart';
import 'fold.dart';
import 'git_page.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'place_icon.dart';
import 'plan_steps.dart';
import 'project_face.dart';
import 'quota_bar.dart';
import 'runtime_info.dart';
import 'section.dart';
import 'session_links.dart';
import 'session_page.dart';
import 'step_rows.dart';
import 'task_menus.dart';
import 'theme.dart';
import 'tokens.gen.dart';
import 'usage_sheet.dart';

typedef _Open = void Function(BuildContext context);

Future<void> showOverview(BuildContext context, Computer computer, Session session) async {
  final open = await showModalBottomSheet<_Open>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: BoxConstraints(maxWidth: 640, maxHeight: MediaQuery.sizeOf(context).height * 0.9),
    builder: (_) => OverviewSheet(computer, session),
  );
  if (context.mounted) open?.call(context);
}

class OverviewSheet extends StatefulWidget {
  const OverviewSheet(this.computer, this.session, {super.key});

  final Computer computer;
  final Session session;

  @override
  State<OverviewSheet> createState() => _OverviewState();
}

class _OverviewState extends State<OverviewSheet> {
  static const _preview = 5;
  late final computer = widget.computer;
  late final chat = computer.conversation(widget.session.id);
  final _topics = <String, Conversation>{};
  bool _allFiles = false;
  bool _allCommands = false;

  @override
  void initState() {
    super.initState();
    computer.addListener(_syncTopics);
    _syncTopics();
  }

  // 话题的子对话从各台电脑的列表取。只订阅一条就能同时收到还没派到子对话的任务。
  void _syncTopics() {
    final ids = {
      for (final s in computer.sessions ?? const <Session>[])
        if (s.topicOf == widget.session.id) s.id,
    };
    for (final id in _topics.keys.toSet().difference(ids)) {
      _topics.remove(id)!.close();
    }
    for (final id in ids) {
      _topics.putIfAbsent(id, () => computer.conversation(id)..open(limit: 1, offline: !computer.live));
    }
  }

  @override
  void dispose() {
    computer.removeListener(_syncTopics);
    for (final topic in _topics.values) {
      topic.close();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: ListenableBuilder(
      listenable: Listenable.merge([chat, ...computer.all()]),
      builder: (context, _) {
        final entries = chat.timeline?.overviewEntries.toList() ?? const <Entry>[];
        return ListenableBuilder(
          listenable: Listenable.merge([...entries, ..._topics.values]),
          builder: (context, _) => _content(entries),
        );
      },
    ),
  );

  Widget _content(List<Entry> entries) {
    final s = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    final session = chat.session ?? widget.session;
    final timeline = chat.timeline;
    final items = entries.map((e) => e.value);
    final plan = items.whereType<PlanItem>().where((p) => p.steps.isNotEmpty).lastOrNull;
    final edits = <String, String>{};
    final diffs = <DiffContent>[];
    final shown = <ToolItem>[];
    final rest = <ToolItem>[];
    for (final tool in items.whereType<ToolItem>()) {
      if (tool.status == ItemStatus.completed) {
        for (final diff in tool.content.whereType<DiffContent>()) {
          diffs.add(diff);
          edits[diff.path] = tool.id;
        }
      }
      if (tool.kind == ToolKind.execute) {
        final ended = tool.status == ItemStatus.completed || tool.status == ItemStatus.cancelled;
        (ended ? rest : shown).add(tool);
      }
    }
    final files = fileChanges(diffs);
    final directory = fileRoots(computer, session).firstOrNull;
    final tasks = _tasks(s, items);
    return ListView(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      children: [
        Center(child: Text(s.overview, style: sizes.title(colors.textPrimary))),
        if (!chat.showLive && timeline != null)
          Center(child: Text(s.lastSynced, style: sizes.meta(colors.textSecondary))),
        if (timeline?.before != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(s.overviewPartial, style: sizes.meta(colors.textSecondary)),
                if (chat.older == OlderPage.failed) Text(s.olderFailed, style: sizes.meta(colors.error)),
                TextButton(
                  onPressed: !chat.live || chat.older == OlderPage.loading ? null : () => chat.loadOlder(retry: true),
                  child: Text(switch (chat.older) {
                    OlderPage.loading => s.olderLoading,
                    OlderPage.failed => s.retry,
                    OlderPage.idle => s.overviewEarlier,
                  }),
                ),
              ],
            ),
          ),
        _info(s, session),
        if (plan != null && timeline != null)
          Section(
            title: '${s.plan} ${doneOf(timeline.stepsOf(plan))}/${plan.steps.length}',
            children: [
              InkWell(
                onTap: () => Navigator.pop<_Open>(context, (context) => SessionPage.revealStep(context, plan.id)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space12, vertical: SpaceTokens.space8),
                  child: PlanSteps(plan, timeline, live: chat.showLive),
                ),
              ),
            ],
          ),
        if (files.isNotEmpty)
          Section(
            title: s.filesChanged(files.length),
            trailing: Flexible(child: DiffCount(diffs)),
            children: [
              for (final path in _allFiles ? files.keys : files.keys.take(_preview))
                _row(
                  LineIcons.fileText,
                  displayPath(path, directory),
                  code: true,
                  value: DiffCount(files[path]!),
                  open: (context) {
                    // 不是 Git 仓库时面板里没有这个文件，回到对话里的改动。
                    final repository =
                        session.workspace?.worktree == true ||
                        computer.projects.where((p) => p.id == session.projectId).firstOrNull?.repository != null;
                    if (repository &&
                        panelProblem(computer.status, computer.client, remote: false) == null &&
                        canOpenDiff(computer, session, path)) {
                      openGit(context, computer, session, PluginDiffLink(path: path));
                    } else {
                      SessionPage.revealStep(context, edits[path]!);
                    }
                  },
                ),
              if (files.length > _preview)
                _more(_allFiles, s.showMoreFiles(files.length - _preview), () => _allFiles = !_allFiles),
            ],
          ),
        if (tasks.isNotEmpty) Section(title: s.overviewTasks, children: tasks),
        if (shown.isNotEmpty || rest.isNotEmpty)
          Section(
            title: '${s.overviewCommands} ${shown.length + rest.length}',
            children: [
              for (final tool in shown.reversed) _command(s, timeline!, tool),
              if (_allCommands)
                for (final tool in rest.reversed) _command(s, timeline!, tool),
              if (rest.isNotEmpty)
                _more(
                  _allCommands,
                  shown.isEmpty ? s.overviewAllCommands(rest.length) : s.overviewMoreCommands(rest.length),
                  () => _allCommands = !_allCommands,
                ),
            ],
          ),
      ],
    );
  }

  Widget _info(Strings s, Session session) {
    final project = computer.projects.where((p) => p.id == session.projectId).firstOrNull;
    final main = session.topicOf == null ? session : computer.find(session.topicOf!, on: computer)?.session;
    final binding = main?.plugins
        ?.where(
          (p) => p.pluginId == 'super-agent' || computer.plugin(p.pluginId)?.manifest.contributes.coordinator == true,
        )
        .firstOrNull;
    final managed = [
      for (final p in computer.projects)
        if (p.kind != ProjectKind.scratch && binding?.projectIds?.contains(p.id) == true)
          _entryRow(ProjectIcon(p, image: computer.imageOf(p), open: false), p.name),
      for (final p in binding?.remoteProjects ?? const <ManagedRemoteProject>[])
        _entryRow(managedProjectIcon(computer, p.projectId, p), p.name ?? p.projectId),
    ];
    final branch = switch (session.workspace) {
      SessionWorkspace(worktree: true, :final branch) => branch,
      null when project?.repository?.worktree == true => project?.repository?.branch,
      _ => null,
    };
    final runtime = chat.runtime;
    final harness = runtime?.harness ?? (session.remote == null ? computer.harnesses[session.runtimeId] : null);
    final model = findModel(runtime, session.config.modelId ?? runtime?.defaultModelId);
    final windows = usageRuntime(computer, session)?.quota?.windows ?? const <QuotaWindow>[];
    Widget percent(num ratio) => _value(formatPercent(ratio), quotaColor(context.colors, ratio));
    return Section(
      title: s.overviewInfo,
      children: [
        ...managed,
        if (managed.isEmpty && project != null)
          _entryRow(
            ProjectIcon(project, image: computer.imageOf(project), open: false),
            project.kind == ProjectKind.scratch ? s.noProject : project.name,
          ),
        if (branch != null && branch.isNotEmpty) _row(LineIcons.gitBranch, branch),
        _entryRow(PlaceIcon.computer(computer, size: context.sizes.icon), computer.host.name),
        _row(
          LineIcons.robot,
          harness == null ? s.assistant : capitalize(harness),
          value: _value(model?.label ?? session.config.modelId ?? s.defaultModel),
        ),
        if (session.partner case final partner?) _row(LineIcons.handshake, partner.name),
        if (chat.timeline?.context case final usage?)
          _row(LineIcons.chartBar, s.contextUsage, value: percent(usage.ratio)),
        for (final window in windows)
          _row(
            LineIcons.gauge,
            '${s.runtimeQuota} · ${quotaLabel(s, window.label)}',
            value: switch (window) {
              QuotaWindow(:final usedRatio?) => percent(usedRatio),
              QuotaWindow(:final remaining?) => _value(s.quotaRemaining(formatQuotaAmount(remaining, window.unit))),
              _ => null,
            },
          ),
      ],
    );
  }

  List<Widget> _tasks(Strings s, Iterable<SessionItem> items) {
    final rows = <Widget>[];
    for (final item in items) {
      if (item is DelegationItem) rows.add(_delegation(item));
      if (item is SubagentItem) {
        final title = subagentTitle(s, item);
        final id = item.childSessionId;
        rows.add(
          _row(
            LineIcons.robot,
            title,
            value: _value(computer.waitingIn(id) ? s.statusWaiting : s.itemStatus(item.status.value)),
            open: (context) =>
                SessionLink.open(context, computer, id, computer.find(id, on: computer)?.session, title: title),
          ),
        );
      }
    }
    if (_topics.isEmpty) return rows;
    final tasks = Tasks(computer.all());
    for (final topic in _topics.values) {
      final source = tasks.find(topic.sessionId);
      if (source == null) continue;
      final sent = <String, Widget>{};
      for (final task in source.dispatched) {
        final (status, color) = taskStatus(context, task);
        sent[task.session.delegatedFrom!.delegationId] = _row(
          LineIcons.paperPlaneTilt,
          titleOf(s, task),
          value: _value(s.chatLinkStatus(status ?? 'unknown'), color),
          open: (context) => SessionPage.open(context, task.computer, task.session),
        );
      }
      for (final entry in topic.timeline?.overviewEntries ?? const <Entry>[]) {
        if (entry.value case final DelegationItem item) sent[item.delegation.id] = _delegation(item);
      }
      if (sent.isNotEmpty) {
        rows.add(
          _row(
            LineIcons.chats,
            s.overviewTopic(mentionTitle(s, source.session)),
            open: (context) => SessionPage.open(context, computer, source.session),
          ),
        );
        rows.addAll(sent.values);
      }
    }
    return rows;
  }

  Widget _delegation(DelegationItem item) {
    final (status, color) = delegationStatus(context, item);
    final title = firstLine(item.task);
    final id = item.delegation.childSessionId;
    final peer = item.delegation.targetPeerId;
    final target = peer == null ? computer : computer.peer(peer);
    return _row(
      LineIcons.paperPlaneTilt,
      title,
      value: _value(status, color),
      open: id == null
          ? null
          : (context) =>
                SessionLink.open(context, target, id, childOf(computer, item.delegation)?.session, title: title),
    );
  }

  Widget _command(Strings s, Timeline timeline, ToolItem tool) {
    final awaiting =
        (tool.status == ItemStatus.pending || tool.status == ItemStatus.running) && timeline.awaiting(tool);
    final denied = tool.status == ItemStatus.failed && timeline.denied(tool);
    return _row(
      LineIcons.terminalWindow,
      stepDetail(s, tool),
      code: true,
      value: tool.status == ItemStatus.completed
          ? null
          : _value(
              awaiting
                  ? s.stepAwaiting
                  : denied
                  ? s.approvalDecision('deny')
                  : s.itemStatus(tool.status.value),
              awaiting
                  ? context.colors.waiting
                  : tool.status == ItemStatus.failed && !denied
                  ? context.colors.error
                  : null,
            ),
      open: (context) => SessionPage.revealStep(context, tool.id),
    );
  }

  Widget _more(bool open, String label, VoidCallback toggle) => TextButton.icon(
    onPressed: () => setState(toggle),
    icon: FoldCaret(open, flip: true, size: context.sizes.icon),
    label: Text(open ? Strings.of(context).showLess : label),
  );

  Widget _value(String text, [Color? color]) =>
      Text(text, style: context.sizes.meta(color ?? context.colors.textSecondary));

  Widget _row(LineIconData icon, String label, {Widget? value, _Open? open, bool code = false}) => _entryRow(
    LineIcon(icon, size: context.sizes.icon, color: context.colors.textSecondary),
    label,
    value: value,
    open: open,
    code: code,
  );

  Widget _entryRow(Widget icon, String label, {Widget? value, _Open? open, bool code = false}) {
    final colors = context.colors;
    final sizes = context.sizes;
    return InkWell(
      onTap: open == null ? null : () => Navigator.pop(context, open),
      child: Container(
        constraints: BoxConstraints(minHeight: sizes.row),
        padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space12, vertical: SpaceTokens.space4),
        child: Row(
          spacing: SpaceTokens.space8,
          children: [
            icon,
            Expanded(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: SpaceTokens.space8,
                children: [
                  Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: code ? sizes.code(colors.textBody) : sizes.ui(colors.textPrimary),
                  ),
                  ?value,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
