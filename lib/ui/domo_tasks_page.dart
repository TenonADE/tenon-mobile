import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/tasks.dart';
import 'app_shell.dart';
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
  Object? _transport;
  String? _plugin;
  List<PluginViewItem>? _items;
  int _read = 0;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _host.addListener(_connect);
    _client.viewChanged.addListener(_changed);
    _connect();
  }

  @override
  void dispose() {
    _host.removeListener(_connect);
    _client.viewChanged.removeListener(_changed);
    if (_plugin != null && _transport == _client.transport) {
      _client.request<PluginView>(_command(false)).ignore();
    }
    super.dispose();
  }

  GetPluginView _command(bool subscribe) =>
      GetPluginView(pluginId: _plugin!, viewId: 'board', sessionId: widget.session.id, subscribe: subscribe);

  void _connect() {
    final plugin = _host.coordinator;
    final id =
        _host.status == ConnectionStatus.open &&
            _client.supports((f) => f.plugins) &&
            plugin != null &&
            widget.session.plugins?.any((b) => b.pluginId == plugin.manifest.id) == true &&
            (plugin.manifest.contributes.panels?.any((p) => p.id == 'board') == true ||
                plugin.manifest.id == 'super-agent')
        ? plugin.manifest.id
        : null;
    if (_transport == _client.transport && _plugin == id) return;
    if (_plugin != null && _transport == _client.transport) {
      _client.request<PluginView>(_command(false)).ignore();
    }
    _read++;
    _transport = _client.transport;
    _plugin = id;
    _items = null;
    _failure = null;
    if (id != null) _load();
  }

  void _changed() {
    final change = _client.viewChanged.value;
    if (_plugin != null &&
        change?.pluginId == _plugin &&
        change?.sessionId == widget.session.id &&
        change?.viewId == 'board') {
      _load();
    }
  }

  Future<void> _load() async {
    final read = ++_read;
    try {
      final result = await _client.request<PluginView>(_command(true));
      if (!mounted || read != _read) return;
      setState(() {
        _items = switch (result.content) {
          PluginListView(:final items) => items,
          _ => null,
        };
        _failure = _items == null ? Strings.of(context).domoOutdated : null;
      });
    } on Exception catch (error) {
      if (mounted && read == _read) {
        setState(() {
          _items = null;
          _failure = '$error';
        });
      }
    }
  }

  /// 执行一条任务上的动作，写了 confirm 的先问用户。完成后电脑会通知列表更新。
  Future<void> _act(PluginAction action, PluginViewItem item) async {
    final s = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final title = pluginText(action.title, s) ?? '';
    if (pluginText(action.confirm, s) case final body?) {
      if (await showConfirm(context, title: title, body: body, action: title) != true) return;
    }
    try {
      await _client.request<PluginActionResult>(
        InvokePluginAction(
          pluginId: _plugin!,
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

  List<Widget> _board(Tasks tasks, Strings s, List<PluginViewItem> items) {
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
    final text = needs ? (detail == null ? '' : title) : [?pluginText(item.status, s), ?detail].join(' · ');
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
    // 派出去的在长按菜单里处理，其余的在这一行上直接操作。
    final actions = menu != null
        ? const <PluginAction>[]
        : [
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
                onPressed: () => _act(action, item),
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
          listenable: Listenable.merge([...widget.computer.all()]),
          builder: (context, _) {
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
                      if (_items case final items?)
                        ..._board(tasks, strings, items)
                      else ...[
                        if (_host.status == ConnectionStatus.open && (_plugin == null || _failure != null))
                          SettingRow(
                            strings.domoBoardFallback,
                            description:
                                _failure ??
                                (_client.ordinary
                                    ? strings.domoRelay
                                    : _client.supports((f) => f.plugins) && _host.coordinator == null
                                    ? strings.domoUnavailable
                                    : strings.domoOutdated),
                            onTap: _failure != null ? _load : null,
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
