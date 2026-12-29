import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/needs_you.dart';
import '../state/tasks.dart';
import 'app_shell.dart';
import 'count_badge.dart';
import 'needs_you_sheet.dart';
import 'session_page.dart';
import 'tall_row.dart';
import 'task_menus.dart';
import 'task_row.dart';
import 'theme.dart';

/// 打开一件要处理的事，只在弹层打开期间订阅会话。
Future<void> _handle(BuildContext context, NeedsYou entry) async {
  // 处理完后点的那一行就没了，不能再用它的 context。
  final shell = AppShell.of(context);
  final strings = Strings.of(context);
  // 从左栏打开的换掉右栏，从对话里打开的盖在上面，返回时还在。
  final from = shell.replaces(context) ? shell.context : shell.navigator.context;
  void open(Task task) => SessionPage.open(from, task.computer, task.session, title: titleOf(strings, task));
  // 分栏时弹层在右栏，左边还能点别的，先关掉上一个。
  shell.navigator.popUntil((route) => route is PageRoute);
  if (entry.failed) return open(entry.task);
  final target = await showNeedsYouSheet(
    shell.navigator.context,
    entry.task,
    entry.sources,
    title: titleOf(strings, entry.task),
  );
  if (target != null && shell.mounted) open(target);
}

/// 等用户处理的一个对话，点开在弹层里处理。出错还没看过的直接进会话。
class NeedsYouRow extends StatelessWidget {
  const NeedsYouRow(this.entry, {super.key});

  final NeedsYou entry;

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
        Task(isAgent: true) => null,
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
      onTap: () => _handle(context, entry),
    );
  }
}

/// 返回键旁边：看着对话 [id] 时，别的对话有几件需要你。只有一件时直接打开它，几件时先列出来。
///
/// 分栏时左栏已经看得到，不显示。
class NeedsElsewhere extends StatelessWidget {
  const NeedsElsewhere(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context) {
    if (AppShell.splitOf(context)) return const SizedBox();
    final computers = AppShell.of(context).widget.computers;
    return ListenableBuilder(
      listenable: computers,
      builder: (context, _) {
        final needs = needsElsewhere(computers.tasks(), id);
        if (needs.isEmpty) return const SizedBox();
        return InkWell(
          onTap: () => needs.length == 1 ? _handle(context, needs.single) : _list(context),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Align(
              alignment: const Alignment(-0.5, 0),
              child: CountBadge(needs.length, label: Strings.of(context).needsElsewhere(needs.length)),
            ),
          ),
        );
      },
    );
  }

  void _list(BuildContext context) {
    final computers = AppShell.of(context).widget.computers;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxWidth: 640, maxHeight: MediaQuery.sizeOf(context).height * 0.9),
      builder: (context) => ListenableBuilder(
        listenable: computers,
        builder: (context, _) {
          final needs = needsElsewhere(computers.tasks(), id);
          return ListView(
            shrinkWrap: true,
            padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 12),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  needs.isEmpty ? Strings.of(context).nothingLeft : Strings.of(context).needsElsewhere(needs.length),
                  style: context.sizes.title(context.colors.textPrimary),
                ),
              ),
              for (final entry in needs) NeedsYouRow(entry),
            ],
          );
        },
      ),
    );
  }
}
