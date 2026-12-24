import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/tasks.dart';
import 'action_sheet.dart';
import 'new_task_page.dart';
import 'snooze.dart';
import 'theme.dart';

/// 任务页里长按弹出的菜单和左滑的操作。[context] 要用整页的，行可能随列表更新消失。
class TaskMenus {
  TaskMenus(this.context, this.computers, this.tasks) : _strings = Strings.of(context);

  final BuildContext context;
  final Computers computers;
  final Tasks tasks;
  final Strings _strings;

  /// 能改名和归档。原生子助手只读，电脑离线时都不能改。
  static bool editable(Task task) => task.computer.manageable && !task.session.readOnly;

  /// 能稍后提醒。[nested] 是挂在别的对话下面的，它跟着上级走，不能单独移动。
  static bool snoozable(Task task, {required bool nested}) =>
      !nested && !task.isAgent && !task.isTopic && task.computer.organizable;

  void task(Task task, {required bool nested}) {
    final Task(:computer, :session, :pin) = task;
    final movable = !nested && !task.isAgent && !task.isTopic;
    final title = titleOf(_strings, task);
    showActionSheet(
      context,
      title,
      detail: session.delegatedFrom == null || nested ? null : dispatchedBy(_strings, task),
      [
        SheetItem(
          _strings.rename,
          icon: Icons.edit_outlined,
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
            icon: Icons.push_pin_outlined,
            onTap: () => _apply([_update(task, UpdateSession(sessionId: session.id, pinned: pin == null))]),
          ),
        if (movable && computer.organizable) ...[
          SheetItem(_strings.pin, icon: Icons.push_pin_outlined, items: _pinItems(task)),
          if (task.snoozed)
            SheetItem(_strings.snoozeCancel, icon: Icons.alarm_off, onTap: () => _snooze([task], null))
          else
            SheetItem(_strings.snooze, icon: Icons.alarm, items: _snoozeItems([task])),
          if (task.groupable)
            _groupItem(
              _strings.chatGroup,
              Icons.forum_outlined,
              {
                for (final ChatGroup(:id, :name) in tasks.chats.values)
                  if (id == task.groupId || tasks.accepts(id, task.folder, moving: task)) id: name,
              },
              task.groupId,
              (group) => _apply([_join(task, group)]),
              none: _strings.chatGroupNone,
            ),
        ],
        SheetItem(_strings.archive, icon: Icons.archive_outlined, divided: true, onTap: () => archive([task])),
      ],
    );
  }

  /// 对话分组在一处列出的成员，新建对话时沿用第一个连着的电脑和项目。
  void chatGroup(ChatGroup shown) {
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
            icon: Icons.add,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => NewTaskPage(
                  computers,
                  computer: first.computer,
                  projectId: first.project?.id,
                  group: Group(id: id, name: name),
                ),
              ),
            ),
          ),
        SheetItem(
          _strings.rename,
          icon: Icons.edit_outlined,
          onTap: () => _rename(
            _strings.groupRename,
            _strings.groupName,
            name,
            (name) => _apply([computers.updateGroup(UpdateGroupList.sessions, id, name)]),
          ),
        ),
        SheetItem(
          _strings.groupPin,
          icon: Icons.push_pin_outlined,
          onTap: () => _apply([for (final task in members) _pin(task, PinScope.global)]),
        ),
        SheetItem(_strings.groupSnooze, icon: Icons.alarm, items: _snoozeItems(members)),
        SheetItem(_strings.groupArchive, icon: Icons.archive_outlined, onTap: () => archive(members)),
        SheetItem(
          _strings.groupDissolve,
          icon: Icons.layers_clear_outlined,
          divided: true,
          onTap: () => _apply([computers.updateGroup(UpdateGroupList.sessions, id, null)]),
        ),
      ],
    );
  }

  /// 项目的菜单，没有能改的时为 null。同一仓库的几个 worktree 合在一行，各自改名和移除，一起换分组。
  VoidCallback? folder(Folder folder) {
    final Folder(:computer, :projects) = folder;
    if (!computer.manageable || projects.isEmpty) return null;
    final many = projects.length > 1;
    final items = [
      if (computer.client.supports((features) => features.displaySettings))
        for (final Project(:id, :name) in projects)
          SheetItem(
            many ? _strings.renameOne(name) : _strings.rename,
            icon: Icons.edit_outlined,
            onTap: () => _rename(
              _strings.rename,
              _strings.projectName,
              name,
              (name) => _apply([computer.client.request<Project>(UpdateProject(projectId: id, name: Nullable(name)))]),
            ),
          ),
      if (computer.organizable)
        _groupItem(
          _strings.projectGroup,
          Icons.folder_copy_outlined,
          {for (final ProjectGroup(:id, :name) in tasks.projectGroups.values) id: name},
          folder.group?.id,
          (group) => _regroup(folder, group),
        ),
      if (computer.client.supports((features) => features.projectRemoval))
        for (final project in projects)
          SheetItem(
            many ? _strings.removeComputer(project.name) : _strings.removeProject,
            icon: Icons.delete_outline,
            divided: project == projects.first,
            onTap: () => _remove(computer, project),
          ),
    ];
    return items.isEmpty ? null : () => showActionSheet(context, folder.project!.name, items);
  }

  void projectGroup(ProjectGroup group) {
    final ProjectGroup(:id, :name, :folders) = group;
    Future<void> update(String? name) => computers.updateGroup(UpdateGroupList.projects, id, name);
    showActionSheet(context, name, [
      SheetItem(
        _strings.rename,
        icon: Icons.edit_outlined,
        onTap: () => _rename(_strings.groupRename, _strings.groupName, name, (name) => _apply([update(name)])),
      ),
      SheetItem(
        _strings.groupDissolve,
        icon: Icons.layers_clear_outlined,
        divided: true,
        onTap: () => _leaveThen(
          // 离线的电脑收不到解散，留着自己的成员。
          tasks.leaving(folders.where((folder) => folder.computer.organizable)),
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

  void archive(List<Task> tasks) => _apply([
    for (final task in tasks) _update(task, UpdateSession(sessionId: task.session.id, archived: true)),
  ], busy: _strings.archiveBusy);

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
      item(_strings.pinOnDevice(task.computer.host.name), PinScope.device),
      if (task.project case Project(:final name)) item(_strings.pinInProject(name), PinScope.project),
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
    IconData icon,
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
        icon: Icons.add,
        divided: groups.isNotEmpty,
        onTap: () => _rename(
          _strings.groupCreateTitle,
          _strings.groupName,
          null,
          (name) => join(Group(id: _newGroupId(), name: name)),
        ),
      ),
      if (current != null) SheetItem(_strings.groupLeave, icon: Icons.remove, onTap: () => join(null)),
    ],
  );

  /// 加入对话分组，[group] 为 null 时退出。
  Future<void> _join(Task task, Group? group) =>
      _update(task, UpdateSession(sessionId: task.session.id, group: Nullable(group)));

  Future<void> _pin(Task task, PinScope? scope) =>
      _update(task, UpdateSession(sessionId: task.session.id, pin: Nullable(scope)));

  Future<void> _snooze(List<Task> tasks, DateTime? at) => _apply([
    for (final task in tasks)
      _update(task, UpdateSession(sessionId: task.session.id, snoozedUntil: Nullable(at?.millisecondsSinceEpoch))),
  ]);

  static Future<void> _update(Task task, UpdateSession command) => task.computer.client.request<Session>(command);

  Future<void> _remove(Computer computer, Project project) async {
    if (await _confirm(_strings.removeProjectTitle(project.name), _strings.removeProjectBody, _strings.remove)) {
      await _apply([
        computer.client.request<Ok>(RemoveProject(projectId: project.id)),
      ], busy: _strings.removeProjectBusy);
    }
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.colors.raised,
        title: Text(title, style: const TextStyle(fontSize: 17)),
        content: Text(body, style: TextStyle(fontSize: 13.5, height: 1.6, color: context.colors.textSecondary)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: context.colors.error),
            child: Text(action),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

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

  /// 随机的 UUID。
  static String _newGroupId() {
    final hex = newRequestId();
    return [
      hex.substring(0, 8),
      hex.substring(8, 12),
      '4${hex.substring(13, 16)}',
      'a${hex.substring(17, 20)}',
      hex.substring(20),
    ].join('-');
  }
}

/// 原生子助手没有自己的名字。
String titleOf(Strings strings, Task task) => switch (task.session.title) {
  null || '' when task.isSubagent => switch (task.number) {
    null => strings.subagentName,
    final number => strings.subagentNumber(number),
  },
  null || '' => strings.untitledTask,
  final title => title,
};

String folderName(Strings strings, Task task) => task.project?.name ?? strings.noProject;

String dispatchedBy(Strings strings, Task task) => switch (task.dispatcher) {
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
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: context.colors.raised,
    title: Text(widget.title, style: const TextStyle(fontSize: 17)),
    content: TextField(
      controller: _text,
      autofocus: true,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _save(),
      decoration: InputDecoration(labelText: widget.label),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
      ),
      TextButton(onPressed: _save, child: Text(Strings.of(context).save)),
    ],
  );
}
