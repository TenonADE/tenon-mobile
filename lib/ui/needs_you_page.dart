import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/computers.dart';
import '../state/needs_you.dart';
import 'connection_notice.dart';
import 'section.dart';
import 'session_page.dart';
import 'theme.dart';

/// 所有电脑上等用户处理的任务和子助手，点开进会话处理。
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

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final (:computer, :session, :task, :count) = entry;
    final name = switch (task.title) {
      null || '' => strings.untitledTask,
      final title => title,
    };
    // 直接进子助手的会话，上级会话里可能还没有它那一行。
    final title = session.id == task.id ? name : strings.subagentOf(name);
    return InkWell(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => SessionPage(computer, session, title: title)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          spacing: 10,
          children: [
            Dot(colors.waitingDot),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, color: colors.textPrimary),
                  ),
                  Text(
                    computer.host.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: colors.textTertiary),
                  ),
                ],
              ),
            ),
            Text(strings.itemCount(count), style: TextStyle(fontSize: 12, color: colors.waiting)),
            Icon(Icons.chevron_right, size: 16, color: colors.textTertiary),
          ],
        ),
      ),
    );
  }
}
