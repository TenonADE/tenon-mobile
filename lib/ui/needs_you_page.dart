import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/computers.dart';
import '../state/needs_you.dart';
import '../state/tasks.dart';
import 'connection_notice.dart';
import 'glass.dart';
import 'needs_you_sheet.dart';
import 'section.dart';
import 'session_page.dart';
import 'tall_row.dart';
import 'task_menus.dart';
import 'task_row.dart';
import 'theme.dart';

/// 所有电脑上等用户处理的对话，点开在弹层里处理。出错还没看过的直接进会话。
///
/// 不列 Domo 自己的，它们标在“对话”页它自己那一行。
class NeedsYouPage extends StatelessWidget {
  const NeedsYouPage(this.computers, this.entries, {super.key});

  final Computers computers;
  final List<NeedsYou> entries;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: EdgeFade(
          bottom: (24, 84),
          child: ListView(
            padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
            children: [
              Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 10), child: PageTitle(strings.needsYou)),
              for (final computer in computers.all)
                if (!computer.healthy)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: ConnectionNotice(computer, list: true),
                  ),
              if (entries.isEmpty)
                EmptyHint(
                  strings.nothingNeedsYou,
                  strings.nothingNeedsYouHint,
                  loading: computers.all.any((computer) => computer.loading),
                )
              else
                Section(children: [for (final entry in entries) _Entry(entry)]),
            ],
          ),
        ),
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry(this.entry);

  final NeedsYou entry;

  /// 只在弹层打开期间订阅会话。
  Future<void> _handle(BuildContext context, String title) async {
    // 处理完后这一行就没了，不能再用它的 context。
    final navigator = Navigator.of(context);
    final Task(:computer, :session) = entry.task;
    if (entry.failed) {
      await navigator.push(MaterialPageRoute<void>(builder: (_) => SessionPage(computer, session, title: title)));
      return;
    }
    final strings = Strings.of(context);
    final target = await showNeedsYouSheet(context, entry.task, entry.sources, title: title);
    if (target != null && navigator.mounted) {
      await navigator.push(
        MaterialPageRoute<void>(builder: (_) => SessionPage(computer, target.session, title: titleOf(strings, target))),
      );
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
      x: 14,
      medium: true,
      avatar: TaskFace.of(task, size: context.sizes.avatarMedium, behind: colors.raised),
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
      onTap: () => _handle(context, title),
    );
  }
}
