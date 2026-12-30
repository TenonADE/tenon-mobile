import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/tasks.dart';
import 'app_shell.dart';
import 'background_bar.dart';
import 'confirm.dart';
import 'connection_notice.dart';
import 'line_icon.dart';
import 'plugin_toggle.dart';
import 'project_face.dart';
import 'tokens.gen.dart';
import 'section.dart';
import 'session_page.dart';
import 'tall_row.dart';
import 'task_menus.dart';
import 'theme.dart';

/// Domo 派出的，见 [Task.sent]。它们可能在其他电脑上，要从全部电脑里找。
List<Task> _sentBy(Tasks tasks, Session domo) => tasks.find(domo.id)?.sent ?? const [];

/// Domo 对话顶栏里的入口，有任务要用户处理时带橙点。
class DomoTasksButton extends StatelessWidget {
  const DomoTasksButton(this.computer, this.session, {super.key});

  final Computer computer;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ListenableBuilder(
      listenable: Listenable.merge([...computer.all()]),
      builder: (context, _) => Stack(
        children: [
          IconButton(
            onPressed: () => AppShell.open(context, DomoTasksPage(computer, session)),
            tooltip: Strings.of(context).domoTasks,
            style: IconButton.styleFrom(
              fixedSize: const Size.square(44),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: LineIcon(LineIcons.paperPlaneTilt, size: context.sizes.iconToolbar, color: colors.textPrimary),
          ),
          if (_sentBy(Tasks(computer.all()), session).any(_waits))
            Positioned(top: 6, right: 6, child: Dot(colors.waitingDot)),
        ],
      ),
    );
  }
}

/// 输入框托盘顶上的一行，和后台任务同样式：记下但没开始的有几件，点开任务面板。
class UnstartedBar extends StatelessWidget {
  const UnstartedBar(this.computer, this.session, {super.key});

  final Computer computer;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final board = computer.board(session.id);
    return ListenableBuilder(
      listenable: board,
      builder: (context, _) {
        final count = board.group('todo').length;
        if (count == 0) return const SizedBox.shrink();
        final color = context.colors.textSecondary;
        return TrayLine(
          Strings.of(context).domoUnstarted(count),
          icon: LineIcon(LineIcons.listBullets, size: context.sizes.icon, color: color),
          onTap: () => AppShell.open(context, DomoTasksPage(computer, session)),
          trailing: LineIcon(LineIcons.caretRight, size: context.sizes.icon, color: color),
        );
      },
    );
  }
}

/// 它或它的子对话要用户处理。
bool _waits(Task task) => task.needsUser || task.needBelow != null;

/// 一个 Domo 的任务和状态，按等用户决定、未开始、进行中、未同步、已结束分开。点开进入那个对话。
class DomoTasksPage extends StatefulWidget {
  const DomoTasksPage(this.computer, this.session, {super.key});

  final Computer computer;
  final Session session;

  @override
  State<DomoTasksPage> createState() => _DomoTasksPageState();
}

class _DomoTasksPageState extends State<DomoTasksPage> {
  /// 已结束的先列这么多条。
  static const _visible = 5;
  bool _all = false;
  late final _host = widget.computer;
  late final _client = _host.client;
  late final _board = _host.board(widget.session.id);

  /// 执行一条任务上的动作，写了 confirm 的先问用户。完成后电脑会通知列表更新。
  Future<void> _act(PluginAction action, PluginViewItem item, String subject) async {
    final s = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final title = pluginText(action.title, s) ?? '';
    if (pluginText(action.confirm, s) case final confirm?) {
      final body = '$subject\n$confirm';
      final sure = await showConfirm(context, title: title, body: body, decline: s.back, action: title);
      if (sure != true) return;
    }
    try {
      await _client.request<PluginActionResult>(
        InvokePluginAction(
          pluginId: _board.plugin!,
          actionId: action.id,
          viewId: 'board',
          itemId: item.id,
          sessionId: widget.session.id,
          values: const {},
        ),
      );
    } on Exception catch (error) {
      if (messenger.mounted) messenger.showSnackBar(SnackBar(content: Text(s.changeFailed('$error'))));
    }
  }

  Widget _more(Strings strings, int hidden) => TextButton(
    style: TextButton.styleFrom(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16),
    ),
    onPressed: () => setState(() => _all = !_all),
    child: Text(_all ? strings.showLess : strings.showMore(hidden)),
  );

  List<Widget> _sections(Tasks tasks, Strings s, List<PluginViewItem> items) {
    final needs = items.where((i) => i.group == 'needs').toList();
    final todo = items.where((i) => i.group == 'todo').toList();
    final active = items.where((i) => i.group == 'tasks' && i.tone != PluginViewItemTone.waiting).toList();
    final finished = items.where((i) => i.group == 'finished').toList();
    final failed = active.where((i) => i.tone == PluginViewItemTone.error).length;
    final summary = [
      if (active.length > failed) s.domoDoing(active.length - failed),
      if (failed > 0) s.domoFailed(failed),
      if (todo.isNotEmpty) s.domoUnstarted(todo.length),
      if (needs.isNotEmpty) s.domoWaiting(needs.length),
    ];
    final main = tasks.find(widget.session.id);
    final hidden = finished.length > _visible + 1 ? finished.length - _visible : 0;
    Widget section(String title, List<PluginViewItem> list, {int hidden = 0}) => Section(
      title: title,
      children: [
        for (final item in _all ? list : list.take(list.length - hidden)) _item(tasks, s, item),
        if (hidden > 0) _more(s, hidden),
      ],
    );
    return [
      if (main != null)
        Center(
          child: Column(
            spacing: SpaceTokens.space4,
            children: [
              TaskFace.of(main, size: context.sizes.avatar + SpaceTokens.space16),
              Text(titleOf(s, main), style: context.sizes.title(context.colors.textPrimary)),
              if (items.isNotEmpty)
                Text(
                  summary.isEmpty ? s.domoQuiet : summary.join(s.domoSep),
                  style: context.sizes.meta(context.colors.textSecondary),
                ),
            ],
          ),
        ),
      if (items.isEmpty) EmptyHint(s.domoTasksEmpty, s.domoTasksHint, loading: false),
      if (needs.isNotEmpty) section(s.domoTasksNeeds(needs.length), needs),
      if (todo.isNotEmpty) section(s.domoTasksTodo(todo.length), todo),
      if (active.isNotEmpty) section(s.domoTasksRunning(active.length), active),
      if (finished.isNotEmpty) section(s.domoTasksFinished(finished.length), finished, hidden: hidden),
    ];
  }

  Widget _item(Tasks tasks, Strings s, PluginViewItem item) {
    final needs = item.group == 'needs';
    final title = pluginText(item.title, s) ?? '';
    final detail = pluginText(item.detail, s);
    // 分组名已经写了未开始，第二行只写要求。
    final status = item.group == 'todo' ? null : pluginText(item.status, s);
    final text = needs ? (detail == null ? '' : title) : [?status, ?detail].join(' · ');
    final link = item.link;
    final place = item.place;
    final owner = place?.peerId == null ? _host : _host.peer(place!.peerId!);
    final project = owner?.projects.where((p) => p.id == place?.projectId).firstOrNull;
    final harness = owner?.harnesses[place?.runtimeId];
    final target = link is PluginSessionLink ? tasks.find(link.sessionId) : null;
    final available =
        target != null &&
        (link is! PluginSessionLink || link.peerId == null || _host.peer(link.peerId!) == target.computer);
    final colors = context.colors;
    final tone = switch (item.tone) {
      PluginViewItemTone.error => colors.error,
      PluginViewItemTone.waiting => colors.waiting,
      PluginViewItemTone.success => colors.success,
      _ => colors.textSecondary,
    };
    final menu = available && target.session.id != widget.session.id && TaskMenus.editable(target)
        ? () => TaskMenus(context, tasks).task(target, nested: false)
        : null;
    final actions = [
      for (final action in _host.coordinator?.manifest.contributes.actions ?? const <PluginAction>[])
        if (action.fields.isEmpty && (item.actions?.contains(action.id) ?? false)) action,
    ];
    return InkWell(
      onTap: !available ? null : () => SessionPage.open(context, target.computer, target.session),
      onLongPress: menu,
      onSecondaryTap: kIsWeb ? null : menu,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
        child: Row(
          spacing: SpaceTokens.space12,
          children: [
            ProjectFace(
              project,
              size: context.sizes.avatarMedium,
              harness: harness,
              tagged: harness != null,
              image: owner?.imageOf(project),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          needs && detail != null ? detail : title,
                          style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                        ),
                      ),
                      if (clock(item.updatedAt ?? 0, tasks.now) case final time?)
                        Text(time, style: context.sizes.meta(colors.textTertiary)),
                    ],
                  ),
                  if (text.isNotEmpty) Text(text, style: context.sizes.meta(tone)),
                  if (place != null)
                    Text(
                      [?project?.name, owner?.host.name ?? s.otherComputer, ?harness].join(' · '),
                      style: context.sizes.meta(colors.textTertiary),
                    ),
                  if (link is PluginSessionLink && !available)
                    Text(s.domoUnpaired, style: context.sizes.meta(colors.textSecondary)),
                ],
              ),
            ),
            for (final action in actions)
              TextButton(
                onPressed: () => _act(action, item, needs && detail != null ? detail : title),
                style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: EdgeInsets.zero),
                child: Text(pluginText(action.title, s) ?? '', style: context.sizes.meta(colors.textSecondary)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: PageArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([...widget.computer.all(), _board]),
          builder: (context, _) {
            final failure = _board.outdated ? strings.domoOutdated : _board.error;
            final tasks = Tasks(widget.computer.all());
            final sent = _sentBy(tasks, widget.session);
            final needs = sent.where(_waits).toList();
            final running = sent.where((task) => !_waits(task) && task.running).toList();
            final stale = sent.where((task) => !_waits(task) && task.busy && !task.running).toList();
            final finished = sent.where((task) => !_waits(task) && !task.busy).toList();
            final hidden = finished.length > _visible + 1 ? finished.length - _visible : 0;
            List<Widget> section(String title, Iterable<Task> list, [Widget? more]) => [
              if (list.isNotEmpty)
                Section(title: title, children: [for (final task in list) _row(context, tasks, task), ?more]),
            ];
            return Column(
              children: [
                PageBar(strings.domoTasks),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.only(top: 4, bottom: MediaQuery.paddingOf(context).bottom + 12),
                    children: [
                      for (final computer in tasks.computers)
                        if (computer.status == ConnectionStatus.open && !computer.healthy)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            child: ConnectionNotice(computer, page: 'domo_tasks'),
                          ),
                      if (_board.items case final items?)
                        ..._sections(tasks, strings, items)
                      else ...[
                        if (_host.status == ConnectionStatus.open && (_board.plugin == null || failure != null))
                          SettingRow(
                            strings.domoBoardFallback,
                            description:
                                failure ??
                                (_client.ordinary
                                    ? strings.domoRelay
                                    : _client.supports((f) => f.plugins) && _host.coordinator == null
                                    ? strings.domoUnavailable
                                    : strings.domoOutdated),
                            onTap: failure != null ? _board.load : null,
                          ),
                        if (sent.isEmpty)
                          EmptyHint(
                            strings.domoTasksEmpty,
                            strings.domoTasksHint,
                            loading: tasks.computers.any((computer) => computer.loading),
                          ),
                        ...section(strings.domoTasksNeeds(needs.length), needs),
                        ...section(strings.domoTasksRunning(running.length), running),
                        ...section(strings.domoTasksStale(stale.length), stale),
                        ...section(
                          strings.domoTasksFinished(finished.length),
                          hidden > 0 && !_all ? finished.take(_visible) : finished,
                          hidden == 0 ? null : _more(strings, hidden),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _row(BuildContext context, Tasks tasks, Task task) {
    final strings = Strings.of(context);
    final Task(:computer, :session) = task;
    final (status, color) = taskStatus(context, task);
    final folder = folderName(strings, task);
    return TallRow(
      x: 14,
      medium: true,
      emphasized: _waits(task) || task.status == TaskStatus.unread,
      avatar: TaskFace.of(task, size: context.sizes.avatarMedium),
      name: titleOf(strings, task),
      time: clock(task.latest, tasks.now),
      below: status == null
          ? WhereLine(project: folder, computer: computer)
          : StatusLine(strings.chatLinkStatus(status), color: color, project: folder, computer: computer),
      dim: computer.showOffline,
      onTap: () => SessionPage.open(context, computer, session),
      onLongPress: TaskMenus.editable(task) ? () => TaskMenus(this.context, tasks).task(task, nested: false) : null,
    );
  }
}

(String?, Color?) taskStatus(BuildContext context, Task task) {
  final colors = context.colors;
  final Task(:computer, :session) = task;
  return switch (task.needBelow ?? task.status) {
    TaskStatus.waiting => ('waiting', colors.waiting),
    TaskStatus.failed => ('error', colors.error),
    TaskStatus.running => ('running', null),
    TaskStatus.background => ('background', null),
    TaskStatus.stale => ('stale', null),
    TaskStatus.unread || TaskStatus.idle => switch (computer.activityOf(session.id)?.status) {
      ExecutionStatus.completed => ('done', colors.success),
      ExecutionStatus.cancelled => ('cancelled', null),
      _ => (null, null),
    },
  };
}
