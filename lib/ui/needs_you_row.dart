import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/needs_you.dart';
import '../state/tasks.dart';
import 'app_shell.dart';
import 'needs_you_sheet.dart';
import 'session_page.dart';
import 'tall_row.dart';
import 'task_menus.dart';
import 'task_row.dart';
import 'theme.dart';

/// 等用户处理的一个对话，点开在弹层里处理。出错还没看过的直接进会话。
class NeedsYouRow extends StatelessWidget {
  const NeedsYouRow(this.entry, {super.key});

  final NeedsYou entry;

  /// 只在弹层打开期间订阅会话。
  Future<void> _handle(BuildContext context, String title) async {
    // 处理完后这一行就没了，不能再用它的 context。
    final shell = AppShell.of(context);
    final Task(:computer, :session) = entry.task;
    if (entry.failed) {
      return SessionPage.open(context, computer, session, title: title);
    }
    final strings = Strings.of(context);
    // 分栏时弹层在右栏，左边还能点别的，先关掉上一个。
    shell.navigator.popUntil((route) => route is PageRoute);
    final target = await showNeedsYouSheet(shell.navigator.context, entry.task, entry.sources, title: title);
    if (target != null && shell.mounted) {
      SessionPage.open(shell.context, computer, target.session, title: titleOf(strings, target));
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final (:task, :sources, :failed) = entry;
    final computer = task.computer;
    final title = titleOf(strings, task);
    final source = sources.firstOrNull ?? task;
    final count = sources.fold(0, (sum, item) => sum + item.waitingCount);
    return TallRow(
      x: 16,
      medium: true,
      avatar: TaskFace.of(task, size: context.sizes.avatarMedium),
      name: title,
      beside: switch (task) {
        Task(behind: _?) => dispatchedBy(strings, task),
        Task(main: final main?) => strings.topicOf(titleOf(strings, main)),
        _ => folderName(strings, task),
      },
      time: clock(task.latest, DateTime.now()),
      // 要决定什么或出错的原因，由电脑取好。
      below: StatusLine(
        computer.activityOf(source.session.id)?.text ?? (failed ? strings.statusFailed : strings.statusWaiting),
        color: failed ? colors.error : colors.waiting,
        computer: computer,
      ),
      end: [
        if (count > 1) RowNote(strings.needsCount(count)),
        StatusMark(failed ? TaskStatus.failed : TaskStatus.waiting),
      ],
      selected: AppShell.viewing(context, computer, task.session.id),
      onTap: () => _handle(context, title),
    );
  }
}
