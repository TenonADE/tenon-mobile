import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../l10n/strings.dart';
import '../state/computers.dart';
import '../state/needs_you.dart';
import 'connection_notice.dart';
import 'needs_you_sheet.dart';
import 'section.dart';
import 'session_page.dart';
import 'theme.dart';

/// 所有电脑上等用户处理的任务和子助手，点开在弹层里处理。出错还没看过的直接进会话。
class NeedsYouPage extends StatelessWidget {
  const NeedsYouPage(this.computers, this.entries, {super.key});

  final Computers computers;
  final List<NeedsYou> entries;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            PageTitle(strings.needsYou),
            for (final computer in computers.all)
              if (!computer.healthy) ConnectionNotice(computer),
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
    final computer = entry.computer;
    final session = entry.session;
    if (entry.failed) {
      await navigator.push(MaterialPageRoute<void>(builder: (_) => SessionPage(computer, session, title: title)));
      return;
    }
    // 要处理的条目不论多早都会一起给出，别的内容用不上，取一条就够。
    final conversation = computer.conversation(session.id)..open(limit: 1);
    final enter = await showNeedsYouSheet(context, computer, session, conversation, title: title);
    conversation.close();
    if (enter) {
      await navigator.push(MaterialPageRoute<void>(builder: (_) => SessionPage(computer, session, title: title)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final (:computer, :session, :task, :number, :count, :failed, agent: _) = entry;
    final name = switch (task.title) {
      null || '' => strings.untitledTask,
      final title => title,
    };
    // 直接处理子助手的会话，上级会话里可能还没有它那一行。
    final title = session.id == task.id
        ? name
        : number == null
        ? strings.subagentOf(name)
        : strings.subagentNumbered(number, name);
    return InkWell(
      onTap: () => _handle(context, title),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          spacing: 10,
          children: [
            Dot(failed ? colors.error : colors.waitingDot),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.sizes.ui(colors.textPrimary),
                  ),
                  Text(
                    computer.host.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.sizes.meta(colors.textTertiary),
                  ),
                ],
              ),
            ),
            Text(
              failed ? strings.statusFailed : strings.itemCount(count),
              style: context.sizes.meta(failed ? colors.error : colors.waiting),
            ),
            Icon(PhosphorIcons.caretRight, size: 16, color: colors.textTertiary),
          ],
        ),
      ),
    );
  }
}
