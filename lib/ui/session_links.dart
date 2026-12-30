import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/message_input.dart';
import 'session_page.dart';
import 'theme.dart';
import 'tokens.gen.dart';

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
        for (final id in item.references ?? const <String>[]) SessionLink(computer, SessionMention(id, '')),
        for (final m in item.remoteReferences ?? const <RemoteSessionReferencesItem>[])
          SessionLink(computer, SessionMention(m.sessionId, m.title ?? '', peerId: m.peerId)),
      ],
    ),
  );
}

class SessionLink extends StatelessWidget {
  const SessionLink(this.computer, this.ref, {super.key});
  final Computer computer;
  final SessionMention ref;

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

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final peer = ref.peerId;
    final host = peer == null ? computer : computer.peer(peer);
    final session = host?.find(ref.id, on: host)?.session;
    final title = session == null && ref.title.isNotEmpty ? ref.title : mentionTitle(s, session);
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
