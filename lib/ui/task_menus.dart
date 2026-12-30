import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/tasks.dart';
import 'action_sheet.dart';
import 'app_shell.dart';
import 'confirm.dart';
import 'domo_page.dart';
import 'import_sheet.dart';
import 'line_icon.dart';
import 'new_task_page.dart';
import 'project_sheet.dart';
import 'snooze.dart';
import 'theme.dart';

/// 对话列表里长按弹出的菜单和左滑的操作。[context] 要用整页的，行可能随列表更新消失。
class TaskMenus {
  TaskMenus(this.context, this.tasks) : _strings = Strings.of(context);

  final BuildContext context;
  final Tasks tasks;
  final Strings _strings;

  /// 能改名和归档。Domo 不归档，原生子 Agent 只读，电脑离线时都不能改。
  static bool editable(Task task) => !task.isAgent && task.computer.manageable && !task.session.readOnly;

  /// 能稍后提醒。[nested] 是挂在别的对话下面的，它跟着上级走，不能单独移动。Domo 派出的置顶后才在列表里。
  static bool snoozable(Task task, {required bool nested}) =>
      !nested &&
      !task.isAgent &&
      !task.isTopic &&
      (task.behind == null || task.pin != null) &&
      task.computer.organizable;

  static bool canMarkRead(Task task) =>
      !task.isAgent &&
      task.computer.live &&
      task.status != TaskStatus.waiting &&
      (task.due ||
          task.failureUnseen ||
          task.computer.activityOf(task.session.id)?.status == ExecutionStatus.completed &&
              task.computer.unseen(task.session.id));

  SheetItem _readItem(Task task) => SheetItem(_strings.markRead, icon: LineIcons.check, onTap: () => markRead([task]));

  /// “需要你”里的失败行和不支持管理对话的旧电脑只提供已读操作。
  void readMenu(Task task) => showActionSheet(context, titleOf(_strings, task), [_readItem(task)]);

  Future<void> markRead(List<Task> tasks, {VoidCallback? refresh}) async {
    final shell = AppShell.of(context);
    final done = <Task, Future<void> Function()>{};
    Future<void> mark(Task task) async {
      final id = task.session.id;
      if (!task.computer.live) return;
      final undo = await task.computer.markRead(id);
      final reviewing = shell.reviewing == id;
      if (undo == null && !reviewing) return;
      // 分栏时，自动已读后留在“待查看”的那一条也要移走。
      if (reviewing) {
        shell.reviewing = null;
        refresh?.call();
      }
      done[task] = () async {
        await undo?.call();
        if (reviewing && shell.mounted) {
          shell.reviewed(id);
          refresh?.call();
        }
      };
    }

    await _apply([for (final task in tasks) mark(task)]);
    if (done.isEmpty || !context.mounted) return;
    _undo(_strings.markedRead(done.length), done.keys.toList(), () {
      _apply([for (final undo in done.values) undo()]);
    });
  }

  void task(Task task, {required bool nested}) {
    final Task(:computer, :session, :pin) = task;
    final title = titleOf(_strings, task);
    if (task.isAgent) {
      showActionSheet(context, title, [
        if (computer.canOpenTopic(session))
          SheetItem(
            _strings.topicOpen,
            icon: LineIcons.chatPlus,
            onTap: () => AppShell.open(
              context,
              NewTaskPage(AppShell.of(context).widget.computers, computer: computer, main: session),
            ),
          ),
        SheetItem(
          _strings.domoTitle,
          icon: LineIcons.gearSix,
          onTap: () => DomoPage.settings(context, computer, session),
        ),
      ]);
      return;
    }
    final movable = !nested && !task.isTopic;
    showActionSheet(
      context,
      title,
      detail: session.delegatedFrom == null || nested ? null : dispatchedBy(_strings, task),
      [
        if (canMarkRead(task)) _readItem(task),
        SheetItem(
          _strings.rename,
          icon: LineIcons.pencilSimple,
          onTap: () => _rename(
            _strings.rename,
            _strings.taskName,
            session.title,
            (name) => _apply([_update(task, UpdateSession(sessionId: session.id, title: name))]),
          ),
        ),
        if (movable && !computer.organizable)
          SheetItem(
            pin == null ? _strings.pin : _strings.unpin,
            icon: pin == null ? LineIcons.pushPin : LineIcons.pushPinSlash,
            onTap: () => _apply([_update(task, UpdateSession(sessionId: session.id, pinned: pin == null))]),
          ),
        if (movable && computer.organizable) SheetItem(_strings.pin, icon: LineIcons.pushPin, items: _pinItems(task)),
        if (snoozable(task, nested: nested)) ...[
          if (task.snoozed)
            SheetItem(_strings.snoozeCancel, icon: LineIcons.alarmSlash, onTap: () => _snooze([task], null))
          else
            SheetItem(_strings.snooze, icon: LineIcons.alarm, items: _snoozeItems([task])),
          if (task.groupable)
            _groupItem(
              _strings.chatGroup,
              LineIcons.chats,
              {
                for (final ChatGroup(:id, :name) in tasks.chats.values)
                  if (id == task.groupId || tasks.accepts(id, task.folder, moving: task)) id: name,
              },
              task.groupId,
              (group) => _apply([_join(task, group)]),
              none: _strings.chatGroupNone,
            ),
        ],
        SheetItem(_strings.archive, icon: LineIcons.archive, divided: true, onTap: () => archive([task])),
      ],
    );
  }

  /// 对话分组在一处列出的成员，新建对话时沿用第一个连着的电脑和项目。
  void chatGroup(Computers computers, ChatGroup shown) {
    final (:id, :name, tasks: _) = shown;
    final all = tasks.chats[id]!.tasks;
    final members = [
      for (final task in all)
        if (task.computer.organizable) task,
    ];
    final away = [
      for (final task in all)
        if (!shown.tasks.contains(task)) task,
    ];
    final first = shown.tasks.firstWhere((task) => task.computer.organizable);
    showActionSheet(
      context,
      name,
      detail: away.isEmpty
          ? null
          : _strings.groupAway(
              away.length,
              {
                for (final task in away)
                  [
                    if (task.computer != first.computer) task.computer.host.name,
                    folderName(_strings, task),
                  ].join(' · '),
              }.join(_strings.listSeparator),
            ),
      [
        if (tasks.accepts(id, first.folder))
          SheetItem(
            _strings.groupNewTask,
            icon: LineIcons.plus,
            onTap: () => AppShell.open(
              context,
              NewTaskPage(
                computers,
                computer: first.computer,
                projectId: first.folder.project?.id,
                group: Group(id: id, name: name),
              ),
            ),
          ),
        SheetItem(
          _strings.rename,
          icon: LineIcons.pencilSimple,
          onTap: () => _rename(
            _strings.groupRename,
            _strings.groupName,
            name,
            (name) => _apply([computers.updateGroup(UpdateGroupList.sessions, id, name)]),
          ),
        ),
        SheetItem(
          _strings.groupPin,
          icon: LineIcons.pushPin,
          onTap: () => _apply([for (final task in members) _pin(task, PinScope.global)]),
        ),
        SheetItem(_strings.groupSnooze, icon: LineIcons.alarm, items: _snoozeItems(members)),
        SheetItem(_strings.groupArchive, icon: LineIcons.archive, onTap: () => archive(members)),
        SheetItem(
          _strings.groupDissolve,
          icon: LineIcons.selectionSlash,
          divided: true,
          onTap: () => _apply([computers.updateGroup(UpdateGroupList.sessions, id, null)]),
        ),
      ],
    );
  }

  /// 电脑那一行的菜单。移除在设置里。
  void computer(Computers computers, Computer computer) => showActionSheet(context, computer.host.name, [
    SheetItem(
      _strings.newChatOnComputer,
      icon: LineIcons.notePencil,
      onTap: () => AppShell.open(context, NewTaskPage(computers, computer: computer)),
    ),
  ]);

  /// 项目的菜单，“无项目”没有。同一仓库的几个 worktree 合在一行，各自编辑和移除，一起换分组，新建对话在代表它们的那个里。
  ///
  /// 不能导入时隐藏入口，在菜单里说明原因。
  VoidCallback? folder(Computers computers, Folder folder) {
    final Folder(:computer, :projects) = folder;
    if (projects.isEmpty) return null;
    final many = projects.length > 1;
    final main = projects.first;
    final problem = importProblem(_strings, computer);
    final items = [
      SheetItem(
        _strings.newChatInProject,
        icon: LineIcons.notePencil,
        onTap: () => AppShell.open(context, NewTaskPage(computers, computer: computer, projectId: main.id)),
      ),
      for (final project in projects)
        SheetItem(
          many ? _strings.editOne(project.name) : _strings.editProject,
          icon: LineIcons.pencilSimple,
          onTap: () => showProjectSheet(context, computer, project),
        ),
      if (problem == null)
        SheetItem(
          _strings.importChat,
          icon: LineIcons.downloadSimple,
          onTap: () => showImportSheet(context, computer, main),
        ),
      if (computer.organizable)
        _groupItem(
          _strings.projectGroup,
          LineIcons.folders,
          {for (final ProjectGroup(:id, :name) in tasks.projectGroups.values) id: name},
          folder.group?.id,
          (group) => _regroup(folder, group),
        ),
      if (computer.manageable && computer.client.supports((features) => features.projectRemoval))
        for (final project in projects)
          SheetItem(
            many ? _strings.removeComputer(project.name) : _strings.removeProject,
            icon: LineIcons.trash,
            divided: project == projects.first,
            onTap: () => _remove(computer, project),
          ),
    ];
    return () => showActionSheet(context, main.name, items, detail: problem);
  }

  void projectGroup(Computers computers, ProjectGroup group) {
    final ProjectGroup(:id, :name) = group;
    Future<void> update(String? name) => computers.updateGroup(UpdateGroupList.projects, id, name);
    showActionSheet(context, name, [
      SheetItem(
        _strings.rename,
        icon: LineIcons.pencilSimple,
        onTap: () => _rename(_strings.groupRename, _strings.groupName, name, (name) => _apply([update(name)])),
      ),
      SheetItem(
        _strings.groupDissolve,
        icon: LineIcons.selectionSlash,
        divided: true,
        onTap: () => _leaveThen(
          // 离线的电脑收不到解散，留着自己的成员。
          tasks.leaving(tasks.foldersIn(id).where((folder) => folder.computer.organizable)),
          _strings.dissolveTitle(name),
          _strings.dissolve,
          () => [update(null)],
        ),
      ),
    ]);
  }

  /// 把一个项目换到 [group]，为 null 时移出。
  Future<void> _regroup(Folder folder, Group? group) {
    final Folder(:computer, :project, :projects, group: current) = folder;
    final name = project!.name;
    return _leaveThen(
      current?.id == group?.id ? const [] : tasks.leaving([folder]),
      group == null ? _strings.projectLeaveTitle(name) : _strings.projectMoveTitle(name, group.name),
      group == null ? _strings.groupLeave : _strings.projectMove,
      () => [
        for (final Project(:id) in projects)
          computer.client.request<Project>(UpdateProject(projectId: id, group: Nullable(group))),
      ],
    );
  }

  /// 确认后先让 [leaving] 退出对话分组，都成功了再做 [change]。没有要退出的就直接做。
  Future<void> _leaveThen(List<Task> leaving, String title, String action, List<Future<void>> Function() change) async {
    if (leaving.isNotEmpty) {
      if (!await _confirm(title, _strings.chatsLeave(leaving.length), action)) return;
      if (!await _apply([for (final task in leaving) _join(task, null)])) return;
    }
    await _apply(change());
  }

  /// 左滑“稍后提醒”，直接选时间。
  void snooze(Task task) => showActionSheet(context, _strings.snooze, _snoozeItems([task]));

  /// 后台命令还在跑的由电脑拒绝，用户确认停掉后再归档，其余的不等。
  Future<void> archive(List<Task> tasks) async {
    final running = await _archive(tasks);
    if (running.isEmpty || !context.mounted) return;
    final body = [
      _strings.archiveStopBody,
      for (final MapEntry(key: task, value: id) in running.entries)
        _strings.archiveItem(titleOf(_strings, task), switch (this.tasks.find(id)) {
          final below? when below != task => _strings.backgroundIn(titleOf(_strings, below)),
          _ => _strings.background,
        }),
    ].join('\n');
    if (!await _confirm(_strings.archiveStopTitle, body, _strings.archiveStop, danger: true)) return;
    await _archive([...running.keys], stop: true);
  }

  /// 返回要先停掉后台命令的对话，和命令所在的那个，可能是它的下级。[stop] 是用户已经同意停掉。
  Future<Map<Task, String?>> _archive(List<Task> tasks, {bool stop = false}) async {
    final running = <Task, String?>{};
    final done = <Task>[];
    // 归档会清理本机记录和草稿。共享已读位置随会话保留。
    final family = {...tasks.expand(_family)};
    final drafts = {for (final task in family) task: task.computer.draftOf(task.session.id)};
    final seen = {
      for (final task in family)
        if (task.session.readSeq == null && !task.computer.unseen(task.session.id))
          task: task.computer.activityOf(task.session.id),
    };
    Future<void> send(Task task) async {
      try {
        await _update(
          task,
          UpdateSession(sessionId: task.session.id, archived: true, stopBackground: stop ? true : null),
        );
        done.add(task);
      } on RequestFailed catch (error) {
        if (error.error case CommandError(code: 'BackgroundRunning', :final sessionId) when !stop) {
          running[task] = sessionId;
        } else {
          rethrow;
        }
      }
    }

    await _apply([for (final task in tasks) send(task)], busy: _strings.archiveBusy);
    if (done.isEmpty || !context.mounted) return running;
    final shell = AppShell.of(context);
    final viewed = shell.split ? shell.archived({for (final task in done.expand(_family)) task.session.id}) : null;
    _undo(_strings.archivedTasks, done, () async {
      Future<void> restore(Task task) async {
        await _update(task, UpdateSession(sessionId: task.session.id, archived: false));
        for (final member in _family(task)) {
          if (seen[member] case final activity?) member.computer.restoreSeen(activity);
          if (drafts[member] case final draft?) member.computer.restoreDraft(member.session.id, draft);
        }
      }

      final all = await _apply([for (final task in done) restore(task)]);
      if (all && viewed != null && shell.mounted) shell.reopen(viewed);
    });
    return running;
  }

  /// 一起归档的：它自己和全部下级，包括派到同一台电脑其他项目里的。
  static Iterable<Task> _family(Task task) => [
    task,
    ...{...task.children, ...task.dispatched.where((below) => below.computer == task.computer)}.expand(_family),
  ];

  List<SheetItem> _pinItems(Task task) {
    final scope = task.pin?.scope;
    SheetItem item(String label, PinScope to) => SheetItem(
      label,
      checked: scope == to,
      // 再点一次取消。
      onTap: () => _apply([_pin(task, scope == to ? null : to)]),
    );
    return [
      item(_strings.pinGlobal, PinScope.global),
      // 只有一台电脑时不提机器置顶，已经选了的仍列出，才能取消。
      if (tasks.computers.length > 1 || scope == PinScope.device)
        item(_strings.pinOnDevice(task.computer.host.name), PinScope.device),
      if (task.folder.project case Project(:final name)) item(_strings.pinInProject(name), PinScope.project),
    ];
  }

  List<SheetItem> _snoozeItems(List<Task> tasks) {
    final now = DateTime.now();
    return [
      for (final (label, at) in snoozeChoices(_strings, now))
        SheetItem(label, note: snoozeText(_strings, at, now), onTap: () => _snooze(tasks, at)),
      SheetItem(
        _strings.snoozeCustom,
        divided: true,
        onTap: () async {
          final at = await pickSnoozeTime(context);
          if (at == null || !context.mounted) return;
          at.isAfter(DateTime.now()) ? _snooze(tasks, at) : _tell(_strings.snoozePast);
        },
      ),
    ];
  }

  /// 换到 [groups] 里的一个、新建和移出。[groups] 是分组 ID 和名字，没有别的可选时写明 [none]。
  SheetItem _groupItem(
    String label,
    LineIconData icon,
    Map<String, String> groups,
    String? current,
    void Function(Group? group) join, {
    String? none,
  }) => SheetItem(
    label,
    icon: icon,
    detail: groups.keys.every((id) => id == current) ? none : null,
    items: [
      for (final MapEntry(key: id, value: name) in groups.entries)
        SheetItem(
          name,
          checked: id == current,
          onTap: () => join(Group(id: id, name: name)),
        ),
      SheetItem(
        _strings.groupCreate,
        icon: LineIcons.plus,
        divided: groups.isNotEmpty,
        onTap: () => _rename(
          _strings.groupCreateTitle,
          _strings.groupName,
          null,
          (name) => join(Group(id: newUuid(), name: name)),
        ),
      ),
      if (current != null) SheetItem(_strings.groupLeave, onTap: () => join(null)),
    ],
  );

  /// 加入对话分组，[group] 为 null 时退出。
  Future<void> _join(Task task, Group? group) =>
      _update(task, UpdateSession(sessionId: task.session.id, group: Nullable(group)));

  Future<void> _pin(Task task, PinScope? scope) =>
      _update(task, UpdateSession(sessionId: task.session.id, pin: Nullable(scope)));

  Future<void> _snooze(List<Task> tasks, DateTime? at) async {
    Future<void> set(Task task, int? until) =>
        _update(task, UpdateSession(sessionId: task.session.id, snoozedUntil: Nullable(until)));
    final before = {
      for (final task in tasks)
        task: task.computer.sessions?.where((s) => s.id == task.session.id).firstOrNull?.snoozedUntil,
    };
    final done = <Task>[];
    await _apply([for (final task in tasks) set(task, at?.millisecondsSinceEpoch).then((_) => done.add(task))]);
    if (done.isEmpty || at == null || !context.mounted) return;
    _undo(_strings.snoozeDone(snoozeText(_strings, at, DateTime.now())), done, () {
      _apply([for (final task in done) set(task, before[task])]);
    });
  }

  void _undo(String title, List<Task> tasks, VoidCallback undo) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title),
            Text(
              tasks.map((task) => titleOf(_strings, task)).join(_strings.listSeparator),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        persist: false,
        action: SnackBarAction(label: _strings.undo, onPressed: undo),
      ),
    );
  }

  static Future<void> _update(Task task, UpdateSession command) => task.computer.client.request<Session>(command);

  Future<void> _remove(Computer computer, Project project) async {
    if (await _confirm(
      _strings.removeProjectTitle(project.name),
      _strings.removeProjectBody,
      _strings.remove,
      danger: true,
    )) {
      await _apply([
        computer.client.request<Ok>(RemoveProject(projectId: project.id)),
      ], busy: _strings.removeProjectBusy);
    }
  }

  /// [danger] 是停掉、移除这类不能撤销的。
  Future<bool> _confirm(String title, String body, String action, {bool danger = false}) async =>
      await showConfirm(context, title: title, body: body, action: action, danger: danger) == true;

  /// 输入名字，没改或取消时不调用 [onSave]。
  Future<void> _rename(String title, String label, String? current, void Function(String name) onSave) async {
    final name = await showDialog<String>(context: context, builder: (_) => _NameDialog(title, label, current ?? ''));
    if (name != null && name != current && context.mounted) onSave(name);
  }

  /// 等修改都有结果，返回是否都成功，没成功时提示。界面随电脑推送的列表更新。[busy] 是还在进行时的说明。
  Future<bool> _apply(List<Future<void>> changes, {String? busy}) async {
    try {
      await changes.wait;
      return true;
    } on ParallelWaitError<List<void>, List<AsyncError?>> catch (failures) {
      final error = failures.errors.nonNulls.first.error;
      _tell(switch (error) {
        Disconnected() => _strings.changeInterrupted,
        RequestFailed() when busy != null && error.isCode('SessionBusy') => busy,
        _ => _strings.changeFailed('$error'),
      });
      return false;
    }
  }

  void _tell(String text) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
}

/// 原生子 Agent 没有自己的名字。
String titleOf(Strings strings, Task task) => switch (task.session.title) {
  null || '' when task.isSubagent => switch (task.number) {
    null => strings.subagentName,
    final number => strings.subagentNumber(number),
  },
  null || '' => strings.untitledTask,
  final title => title,
};

String folderName(Strings strings, Task task) => task.folder.project?.name ?? strings.noProject;

String dispatchedBy(Strings strings, Task task) => switch (task.behind ?? task.dispatcher) {
  null => strings.dispatchedElsewhere,
  final from => strings.dispatchedBy(titleOf(strings, from)),
};

class _NameDialog extends StatefulWidget {
  const _NameDialog(this.title, this.label, this.name);

  final String title;
  final String label;
  final String name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _text = TextEditingController(text: widget.name)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.name.length);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final name = _text.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => CompactDialog(
    title: widget.title,
    action: Strings.of(context).save,
    onDecline: () => Navigator.pop(context),
    onAction: _save,
    child: TextField(
      controller: _text,
      autofocus: true,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _save(),
      style: context.sizes.input(context.sizes.ui(context.colors.textPrimary)),
      decoration: context.colors.inputDecoration(fill: context.colors.popoverInput).copyWith(labelText: widget.label),
    ),
  );
}
