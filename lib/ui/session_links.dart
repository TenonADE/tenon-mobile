import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/message_input.dart';
import 'app_shell.dart';
import 'brief.dart';
import 'html_run_page.dart';
import 'line_icon.dart';
import 'selectable_body.dart';
import 'session_page.dart';
import 'theme.dart';
import 'todo_sheet.dart';
import 'tokens.gen.dart';
import 'workbench_page.dart';

String workbenchName(Strings s, Computer c) => c.all().length > 1 ? c.host.name : s.computer;

String resourceMessage(Strings s, ResourceIssue issue) {
  final name = issue.name ?? s.otherComputer;
  return switch (issue.code) {
    'offline' => s.resourceOffline(name),
    'relay' => s.resourceRelay,
    'PeerNotLinked' => s.resourceUnlinked,
    'TargetOffline' => s.resourceUnreachable(name, issue.target!),
    'PluginUnavailable' => issue.name == null ? s.artifactDisabled : s.resourceDisabled(name),
    'PeerUnsupported' => issue.name == null ? s.mentionUpgrade : s.resourceUpgrade(name),
    'NotFound' => s.resourceGone,
    'partial' => s.todoMovePartial(name),
    'conflict' => s.todoMoveConflict,
    _ => s.sendFailed(issue.code),
  };
}

String noteSource(Strings s, NoteSummary note) =>
    note.site ?? (note.url == null ? null : Uri.tryParse(note.url!)?.host) ?? s.noteSelf;

String mentionTitle(Strings s, Session? session) {
  final title = session?.title
      ?.replaceFirst(RegExp(r'\s*(\[Attached:|</?tenon-event\b).*', caseSensitive: false, dotAll: true), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return title == null || title.isEmpty ? (session?.topicOf == null ? s.untitledTask : s.mentionNewTopic) : title;
}

/// 自己发出的原文。引用跟着文字换行，只有正文里看不到的才单列。
class SentMessageBody extends StatefulWidget {
  const SentMessageBody(this.text, this.item, this.computer, {super.key});
  final String text;
  final UserMessageItem item;
  final Computer? computer;

  @override
  State<SentMessageBody> createState() => _SentMessageBodyState();
}

class _SentMessageBodyState extends State<SentMessageBody> {
  final _links = <int, LinkRecognizer>{};

  @override
  void dispose() {
    for (final link in _links.values) {
      link.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final computer = widget.computer;
    if (computer == null) return _body(context, const []);
    return ListenableBuilder(
      listenable: Listenable.merge(computer.all().toList()),
      builder: (context, _) {
        final refs = sentMentions(widget.text, widget.item);
        final resources = [
          for (final ref in refs)
            if (ref.pinned) SessionLink(computer, ref),
        ];
        final below = [
          for (final ref in refs)
            if (ref.start == null && !ref.pinned) SessionLink(computer, ref),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: SpaceTokens.space4,
          children: [
            if (resources.isNotEmpty) Wrap(spacing: SpaceTokens.space4, children: resources),
            if (widget.text.isNotEmpty) _body(context, refs),
            if (below.isNotEmpty) Wrap(spacing: SpaceTokens.space4, children: below),
          ],
        );
      },
    );
  }

  Widget _body(BuildContext context, List<SessionMention> refs) {
    final SentMessageBody(:item, :text, :computer) = widget;
    final partners = item.partners ?? const <PartnerRef>[];
    final color = context.colors.mineLink;
    final style = TextStyle(color: color);
    final inline = refs.where((m) => m.start != null).toList()..sort((a, b) => a.start!.compareTo(b.start!));
    final spans = <TextSpan>[];
    var offset = 0;
    for (final ref in inline) {
      final start = ref.start!;
      final host = ref.peerId == null ? computer!.device(ref.deviceId) : computer!.peer(ref.peerId!);
      final name = host?.host.name ?? ref.deviceName ?? Strings.of(context).otherComputer;
      final link = _links.putIfAbsent(start, LinkRecognizer.new)
        ..onTap = ref.kind == null
            ? () => SessionLink.open(context, host, ref.id, host?.find(ref.id, on: host)?.session)
            : SessionLink.resourceAction(context, host, ref)
        ..press.onLongPress = () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(name)));
      spans
        ..addAll(markMentions(text.substring(offset, start), partners, style))
        ..add(
          TextSpan(
            text: '@${ref.title}',
            style: style,
            recognizer: link,
            semanticsLabel: ref.peerId == null && ref.deviceId == null ? null : '@${ref.title} · $name',
          ),
        );
      offset = start + ref.title.length + 1;
    }
    spans.addAll(markMentions(text.substring(offset), partners, style));
    return LongText(
      '${item.id}/text',
      text,
      span: TextSpan(children: spans),
      foldedTags: inline.isEmpty && partners.isEmpty
          ? null
          : (end) => Wrap(
              spacing: SpaceTokens.space4,
              children: [
                for (final ref in inline)
                  if (ref.start! + ref.title.length + 1 > end) SessionLink(computer!, ref),
                for (final p in partners)
                  if (!text.substring(0, end).contains('@${p.name}'))
                    Text('@${p.name}', style: context.sizes.meta(color, weight: FontWeight.w600)),
              ],
            ),
    );
  }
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

  static VoidCallback? resourceAction(BuildContext context, Computer? owner, SessionMention ref) {
    if (owner == null || !owner.usable || !(ref.artifact ? owner.artifactsEnabled : owner.todosEnabled)) return null;
    return () {
      final computers = AppShell.of(context).widget.computers;
      switch (ref.kind) {
        case 'todo':
          final todo = owner.todos[ref.id];
          if (todo == null) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Strings.of(context).todoMissing)));
          } else {
            showTodoSheet(context, computers, computer: owner, todo: todo);
          }
        case 'note':
          openNote(context, computers, owner, ref.id);
        case 'artifact':
          final artifact = owner.artifacts.where((a) => a.id == ref.id).firstOrNull;
          openArtifact(context, owner, ref.id, artifact?.title ?? ref.title);
      }
    };
  }

  Widget _resource(BuildContext context, Strings s) {
    final colors = context.colors;
    final mine = draft == null;
    final owner = computer.device(ref.deviceId);
    final remote = owner != computer;
    final show = resourceAction(context, owner, ref);
    final enabled = owner != null && show != null;
    final pinned = ref.pinned && !mine;
    final todo = enabled && ref.kind == 'todo' ? owner.todos[ref.id] : null;
    final note = enabled && ref.kind == 'note' ? owner.notes[ref.id] : null;
    final artifact = enabled && ref.artifact ? owner.artifacts.where((a) => a.id == ref.id).firstOrNull : null;
    final (icon, label) = switch (ref.kind) {
      'todo' => (LineIcons.listChecks, s.todos),
      'note' => (LineIcons.article, s.notes),
      _ => (LineIcons.cube, s.artifacts),
    };
    final separator = s.localeName.startsWith('zh') ? '，' : ', ';
    final status = switch (ref.kind) {
      'todo' when todo?.status == TodoStatus.inProgress => s.todoDoing,
      'todo' when todo?.status == TodoStatus.completed => s.todoCompleted,
      'todo' when todo == null && enabled && !owner.loadingTodos && !owner.todosFailed => s.todoMissing,
      'note' when note == null && enabled && !owner.loadingNotes && !owner.notesFailed => s.noteMissing,
      'todo' when pinned && todo?.note != null => s.todoFromNote(todo!.note!.title),
      'todo' when pinned && todo != null => [
        label,
        owner!.projects.where((p) => p.id == todo.projectId).firstOrNull?.name ?? s.workbenchGlobal,
      ].join(separator),
      'note' when pinned && note != null => [label, noteSource(s, note), s.noteImages(note.imageCount)].join(separator),
      'artifact' when artifact != null => '$label · v${artifact.latestVersion}',
      'artifact' when enabled && !owner.loadingArtifacts && !owner.artifactsFailed => s.workbenchDeleted,
      _ => label,
    };
    final detail = [if (remote) owner?.host.name ?? ref.deviceName ?? s.otherComputer, status].join(' · ');
    final color = mine ? colors.mineLink : colors.textSecondary;
    return Container(
      margin: pinned ? const EdgeInsets.fromLTRB(8, 8, 8, 0) : EdgeInsets.zero,
      decoration: BoxDecoration(color: mine ? colors.hover : colors.selected, borderRadius: TenonRadius.md),
      child: Row(
        mainAxisSize: pinned ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Flexible(
            fit: pinned ? FlexFit.tight : FlexFit.loose,
            child: InkWell(
              onTap: show,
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
                            ref.pinned ? todo?.title ?? note?.title ?? artifact?.title ?? ref.title : ref.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.sizes.ui(
                              mine ? colors.mineLink : colors.textPrimary,
                              weight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            detail,
                            maxLines: pinned ? 2 : 1,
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
              onPressed: () => draft!.unpin(),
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
    final title = ref.title.isNotEmpty ? ref.title : s.untitledTask;
    return DecoratedBox(
      decoration: BoxDecoration(color: context.colors.hover, borderRadius: TenonRadius.md),
      child: InkWell(
        onTap: () => open(context, host, ref.id, session),
        child: Container(
          constraints: BoxConstraints(minHeight: context.sizes.stepRow),
          padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space8),
          child: Align(
            widthFactor: 1,
            child: Text(
              peer == null ? '@$title' : '@$title · ${host?.host.name ?? s.computer}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.sizes.meta(context.colors.mineLink, weight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }
}
