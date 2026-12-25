import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/tasks.dart';
import 'connection_notice.dart';
import 'glass.dart';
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
          Glass(
            shadows: colors.shadow1,
            child: IconButton(
              onPressed: () =>
                  Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DomoTasksPage(computer, session))),
              tooltip: Strings.of(context).domoTasks,
              style: IconButton.styleFrom(
                fixedSize: const Size.square(44),
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: Icon(PhosphorIcons.paperPlaneTilt, size: context.sizes.iconToolbar, color: colors.textPrimary),
            ),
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

/// 一个 Domo 派出的任务和状态，按等用户决定、进行中、未同步、已结束分开。点开进入那个对话。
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

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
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
                        if (!computer.healthy)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            child: ConnectionNotice(computer, list: true),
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
                        hidden == 0
                            ? null
                            : TextButton(
                                onPressed: () => setState(() => _all = !_all),
                                child: Text(_all ? strings.showLess : strings.showMore(hidden)),
                              ),
                      ),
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
    final colors = context.colors;
    final Task(:computer, :session) = task;
    final (status, color) = switch (task.needBelow ?? task.status) {
      TaskStatus.waiting => ('waiting', colors.waiting),
      TaskStatus.failed => ('error', colors.error),
      TaskStatus.running => ('running', colors.link),
      TaskStatus.background => ('background', null),
      TaskStatus.stale => ('stale', null),
      TaskStatus.unread || TaskStatus.idle => switch (computer.activityOf(session.id)?.status) {
        ExecutionStatus.completed => ('done', colors.success),
        ExecutionStatus.cancelled => ('cancelled', null),
        _ => (null, null),
      },
    };
    final folder = folderName(strings, task);
    return TallRow(
      x: 14,
      medium: true,
      avatar: TaskFace.of(task, size: context.sizes.avatarMedium, behind: colors.raised),
      name: titleOf(strings, task),
      time: clock(task.latest, tasks.now),
      below: status == null
          ? WhereLine(project: folder, computer: computer)
          : WhereLine(project: strings.chatLinkStatus(status), color: color, branch: folder, computer: computer),
      dim: computer.status != ConnectionStatus.open,
      onTap: () => SessionPage.open(context, computer, session),
      onLongPress: TaskMenus.editable(task) ? () => TaskMenus(this.context, tasks).task(task, nested: false) : null,
    );
  }
}
