import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/message_search.dart';
import 'line_icon.dart';
import 'project_face.dart';
import 'tall_row.dart';
import 'theme.dart';

/// 临时对话没有项目。
Project? projectOf(Computer computer, String? id) =>
    computer.projects.where((project) => project.id == id && project.kind != ProjectKind.scratch).firstOrNull;

/// 搜到的一条消息：对话名、项目、电脑、时间和命中的那句话。
class MessageHitRow extends StatelessWidget {
  const MessageHitRow(this.hit, {required this.session, required this.selected, required this.onTap, super.key});

  final MessageHit hit;

  /// 已归档的列表还没读到时为 null，这时用结果里带的名字。
  final Session? session;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    final (:computer, :match) = hit;
    final session = this.session;
    final project = projectOf(computer, session?.projectId ?? match.projectId);
    // 可能有换行和缩进，这里只有两行。
    String flat(String text) => text.replaceAll(RegExp(r'\s+'), ' ');
    final (before, word, after) = match.parts;
    return TallRow(
      x: 16,
      avatar: session == null
          ? ProjectFace(project, size: sizes.avatar, image: computer.imageOf(project))
          : TaskFace(
              computer,
              session,
              project: project,
              harness: computer.harnesses[session.runtimeId],
              isAgent: computer.coordinates(session),
              size: sizes.avatar,
            ),
      name: switch (session?.title ?? match.title) {
        null || '' => session?.kind == SessionKind.subagent ? strings.subagentName : strings.untitledTask,
        final title => title,
      },
      beside: match.archived ?? false ? strings.archivedTasks : null,
      emphasized: false,
      time: clock(match.startedAt ?? 0, DateTime.now()),
      below: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 1,
        children: [
          WhereLine(project: project?.name ?? strings.noProject, computer: computer),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: match.role == MessageMatchRole.user ? strings.searchYou : strings.searchAgent,
                  style: TextStyle(color: colors.textTertiary),
                ),
                TextSpan(text: flat(before)),
                TextSpan(
                  text: flat(word),
                  style: TextStyle(color: colors.link, backgroundColor: colors.tint, fontWeight: FontWeight.w600),
                ),
                TextSpan(text: flat(after)),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: sizes.meta(colors.textSecondary),
          ),
        ],
      ),
      selected: selected,
      onTap: onTap,
    );
  }
}

/// 固定在结果下面，写明哪些电脑没搜全和为什么。
class SearchNotes extends StatelessWidget {
  const SearchNotes(this.search, {super.key});

  final MessageSearch search;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final notes = [
      if (search.tooLong) (LineIcons.info, strings.searchTooLong(MessageSearch.maxLength)),
      if (search.full && !search.busy) (LineIcons.info, strings.searchFull(MessageSearch.most)),
      for (final (computers, text) in [
        (search.offline, strings.searchOffline),
        (search.outdated, strings.searchOutdated),
        (search.failed, strings.searchFailed),
      ])
        if (computers.isNotEmpty)
          (LineIcons.plugs, text(computers.map((computer) => computer.host.name).join(strings.nameSeparator))),
    ];
    if (notes.isEmpty) return const SizedBox();
    return Container(
      // 字号很大时可以在里面滚动，不把结果挤没。
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.2),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors['wall.line'])),
      ),
      child: SingleChildScrollView(
        primary: false,
        padding: EdgeInsets.fromLTRB(16, 8, 16, 8 + MediaQuery.paddingOf(context).bottom),
        child: Semantics(
          liveRegion: true,
          child: Column(
            spacing: 6,
            children: [
              for (final (icon, text) in notes)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: LineIcon(icon, size: 16, color: colors.textSecondary),
                    ),
                    Expanded(child: Text(text, style: context.sizes.meta(colors.textSecondary))),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
