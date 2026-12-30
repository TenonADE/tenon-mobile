import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/message_input.dart';
import 'app_shell.dart';
import 'html_run_page.dart';
import 'line_icon.dart';
import 'session_page.dart';
import 'theme.dart';
import 'todo_sheet.dart';
import 'tokens.gen.dart';
import 'workbench_page.dart';

String noteSource(Strings s, NoteSummary note) =>
    note.site ?? (note.url == null ? null : Uri.tryParse(note.url!)?.host) ?? s.noteSelf;

String mentionTitle(Strings s, Session? session) {
  final title = session?.title
      ?.replaceFirst(RegExp(r'\s*(\[Attached:|</?tenon-event\b).*', caseSensitive: false, dotAll: true), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return title == null || title.isEmpty ? (session?.topicOf == null ? s.untitledTask : s.mentionNewTopic) : title;
}

/// 已发送的引用按电脑定位。会话改名后显示新标题，找不到时不显示内部 ID。
class SessionLinks extends StatelessWidget {
  const SessionLinks(this.computer, this.item, {super.key});
  final Computer computer;
  final UserMessageItem item;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(computer.all().toList()),
    builder: (context, _) => Wrap(
      spacing: SpaceTokens.space4,
      children: [
        for (final a in item.resourceReferences ?? const <ResourceReference>[])
          if (a.pluginId == 'workbench' && const {'todo', 'note', 'artifact'}.contains(a.kind))
            SessionLink(computer, SessionMention.resource(a.kind, a.id, a.title)),
        for (final id in item.references ?? const <String>[]) SessionLink(computer, SessionMention(id, '')),
        for (final m in item.remoteReferences ?? const <RemoteSessionReferencesItem>[])
          SessionLink(computer, SessionMention(m.sessionId, m.title ?? '', peerId: m.peerId)),
      ],
    ),
  );
}

class SessionLink extends StatelessWidget {
  const SessionLink(this.computer, this.ref, {super.key, this.draft, this.locked = false});
  final Computer computer;
  final SessionMention ref;
  final MessageInput? draft;
  final bool locked;

  static Future<void> open(BuildContext context, Computer? host, String id, Session? session, {String? title}) async {
    if (session == null && host != null && host.usable) {
      // 已归档的对话不在侧栏里，点开时再查。
      try {
        final result = await host.client.request<ListSessionsResult>(const ListSessions(includeArchived: true));
        session = result.sessions.where((s) => s.id == id).firstOrNull;
      } on Exception {
        // 取不到时和已经移除的对话一样提示。
      }
    }
    if (!context.mounted || ModalRoute.isCurrentOf(context) == false) return;
    if (host != null && session != null) {
      SessionPage.open(context, host, session, title: title);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Strings.of(context).mentionMissing)));
    }
  }

  Widget _resource(BuildContext context, Strings s) {
    final colors = context.colors;
    final mine = draft == null;
    final todo = computer.todos[ref.id];
    final note = computer.notes[ref.id];
    final (icon, label) = switch (ref.kind) {
      'todo' => (LineIcons.listChecks, s.todos),
      'note' => (LineIcons.article, s.notes),
      _ => (LineIcons.cube, s.artifacts),
    };
    final separator = s.localeName.startsWith('zh') ? '，' : ', ';
    final detail = switch (ref.kind) {
      'todo' when ref.pinned && todo?.status == TodoStatus.completed => s.todoCompleted,
      'todo' when ref.pinned && todo == null && computer.todosEnabled && !computer.loadingTodos => s.todoMissing,
      'note' when ref.pinned && note == null && computer.todosEnabled && !computer.loadingNotes => s.noteMissing,
      'todo' when ref.pinned && todo?.note != null => s.todoFromNote(todo!.note!.title),
      'todo' when ref.pinned && todo != null => [
        label,
        computer.projects.where((p) => p.id == todo.projectId).firstOrNull?.name ?? s.workbenchGlobal,
      ].join(separator),
      'note' when ref.pinned && note != null => [
        label,
        noteSource(s, note),
        s.noteImages(note.imageCount),
      ].join(separator),
      _ => label,
    };
    final enabled = ref.artifact ? computer.artifactsEnabled : computer.todosEnabled;
    void show() {
      final computers = AppShell.of(context).widget.computers;
      switch (ref.kind) {
        case 'todo':
          if (todo == null) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.todoMissing)));
          } else {
            showTodoSheet(context, computers, computer: computer, todo: todo);
          }
        case 'note':
          openNote(context, computers, computer, ref.id);
        case 'artifact':
          openArtifact(context, computer, ref.id, ref.title);
      }
    }

    final color = mine ? colors.mineLink : colors.textSecondary;
    return Container(
      margin: ref.pinned ? const EdgeInsets.fromLTRB(8, 8, 8, 0) : EdgeInsets.zero,
      decoration: BoxDecoration(color: mine ? colors.hover : colors.selected, borderRadius: TenonRadius.md),
      child: Row(
        mainAxisSize: ref.pinned ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Flexible(
            fit: ref.pinned ? FlexFit.tight : FlexFit.loose,
            child: InkWell(
              onTap: enabled ? show : null,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    LineIcon(icon, color: color),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ref.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.sizes.ui(
                              mine ? colors.mineLink : colors.textPrimary,
                              weight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            detail,
                            maxLines: ref.pinned ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.sizes.meta(color),
                          ),
                        ],
                      ),
                    ),
                    if (mine && enabled) LineIcon(LineIcons.caretRight, color: color),
                  ],
                ),
              ),
            ),
          ),
          if (!mine && !locked)
            IconButton(
              style: IconButton.styleFrom(minimumSize: const Size.square(44)),
              tooltip: s.remove,
              onPressed: () => draft!.forget(ref),
              icon: LineIcon(LineIcons.x, color: color, size: context.sizes.icon),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    if (ref.kind != null) return _resource(context, s);
    final peer = ref.peerId;
    final host = peer == null ? computer : computer.peer(peer);
    final session = host?.find(ref.id, on: host)?.session;
    final title = (draft != null || session == null) && ref.title.isNotEmpty ? ref.title : mentionTitle(s, session);
    final color = draft == null ? context.colors.mineLink : context.colors.link;
    return DecoratedBox(
      decoration: BoxDecoration(color: context.colors.hover, borderRadius: TenonRadius.md),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: InkWell(
              onTap: () => open(context, host, ref.id, session),
              child: Container(
                // 输入框里和移除按钮同高，消息里不撑高气泡。
                constraints: BoxConstraints(minHeight: draft == null ? context.sizes.stepRow : 44),
                padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space8),
                child: Align(
                  widthFactor: 1,
                  child: Text(
                    peer == null ? '@$title' : '@$title · ${host?.host.name ?? s.computer}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.sizes.meta(color, weight: FontWeight.w600),
                  ),
                ),
              ),
            ),
          ),
          if (draft != null && !locked)
            IconButton(
              tooltip: s.remove,
              onPressed: () => draft!.forget(ref),
              icon: LineIcon(LineIcons.x, color: color, size: context.sizes.icon),
            ),
        ],
      ),
    );
  }
}
