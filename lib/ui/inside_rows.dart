import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/needs_you.dart';
import '../state/timeline.dart';
import 'item_rows.dart';
import 'needs_you_sheet.dart';
import 'reply_card.dart';
import 'request_rows.dart';
import 'session_page.dart';
import 'task_menus.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// 消息流末尾替子 Agent 和 Domo 派出的任务显示的卡片，见 [needsInside]。每件一张，处理完就消失。
List<InsideRow> insideRows(BuildContext context, InsideNeeds needs) {
  final strings = Strings.of(context);
  final rows = <InsideRow>[];
  for (final (task, chat) in needs.entries) {
    final id = task.session.id;
    final name = titleOf(strings, task);
    final source = (name: name, open: () => SessionPage.open(context, task.computer, task.session, title: name));
    if (chat == null) {
      rows.add((id: id, child: _Failed(source, task.computer.activityOf(id)?.text)));
      continue;
    }
    Widget scoped(Widget child) => SessionScope(task.computer, task.session, chat, source: source, child: child);
    final timeline = chat.timeline;
    if (timeline == null) {
      // 还在读时不占位置，没读到才写明原因。
      if (chat.loadFailure != null) rows.add((id: id, child: scoped(const SizedBox())));
      continue;
    }
    for (final itemId in timeline.waitingIds) {
      final entry = timeline.entry(itemId)!;
      rows.add((
        id: '$id/$itemId',
        child: scoped(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              ItemRow(TimelineRow(itemId, [entry]), timeline),
              if (entry.value == timeline.openBatch) BatchNotes(task, chat),
            ],
          ),
        ),
      ));
    }
  }
  return rows;
}

/// 派出的任务出错了，打开那个对话看。
class _Failed extends StatelessWidget {
  const _Failed(this.source, this.reason);

  final RequestSource source;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return ReplyCard(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          SourceLine(source),
          Text(strings.statusFailed, style: context.sizes.ui(colors.error, weight: FontWeight.w600)),
          if (reason case final reason?) Text(reason, style: context.sizes.ui(colors.textPrimary)),
          ActionButton(strings.openTask, onPressed: source.open),
        ],
      ),
    );
  }
}
