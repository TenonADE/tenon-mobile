import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/message_input.dart';
import '../state/new_task.dart';
import 'app_shell.dart';
import 'command_menu.dart';
import 'partner_row.dart';
import 'session_links.dart';
import 'tall_row.dart';
import 'theme.dart';

class MentionMenu extends StatefulWidget {
  const MentionMenu(this.computer, this.chat, this.input, this.query, this.pick, this.menu, {super.key, this.task});
  final Computer computer;
  final Conversation? chat;

  /// 还没建好的对话，这时没有 [chat]。
  final NewTask? task;
  final MessageInput input;
  final String query;
  final void Function(String value, {Partner? partner, SessionMention? session}) pick;
  final GlobalKey<LookupListState> menu;

  @override
  State<MentionMenu> createState() => _MentionMenuState();
}

enum _FileIssue { offline, ordinary, upgrade, project, failed }

class _MentionMenuState extends State<MentionMenu> {
  Computer get computer => widget.computer;
  String? get project => widget.chat == null ? widget.task!.projectId : widget.chat!.session?.projectId;
  bool get files => computer.client.supports((f) => f.fileSearch);
  bool get remote => computer.usable && computer.client.supports((f) => f.remoteProjects);
  Timer? _poll;
  Map<Computer, String>? _peers;
  bool _peerError = false;
  Timer? _typing;
  String? _request;
  Object? _target;
  List<String> _paths = [];
  _FileIssue? _issue;

  @override
  void initState() {
    super.initState();
    if (computer.usable) computer.refreshSessions();
    if (remote) _readPeers();
    _search();
  }

  @override
  void didUpdateWidget(MentionMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!remote) {
      _poll?.cancel();
      _poll = null;
      _peers = null;
      _peerError = false;
    } else if (_peers == null && !_reading) {
      _readPeers();
    }
    _search();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _cancel();
    super.dispose();
  }

  // 手机和目标电脑在线还不够，发消息的电脑也必须能读到对方。
  bool _reading = false;
  Future<void> _readPeers() async {
    _reading = true;
    final peers = <Computer, String>{};
    var failed = false;
    try {
      final result = await computer.client.request<RemoteProjects>(const ListRemoteProjects());
      for (final peer in result.computers) {
        if (peer.state != RemoteComputerState.online || peer.error != null) continue;
        final host = computer.peer(peer.peerId);
        if (host != null && host != computer) peers[host] = peer.peerId;
      }
    } on Exception {
      failed = true;
    }
    _reading = false;
    if (!mounted || !remote) return;
    setState(() {
      _peers = peers;
      _peerError = failed;
    });
    _poll = Timer(const Duration(seconds: 3), _readPeers);
  }

  void _cancel() {
    _typing?.cancel();
    _typing = null;
    if (_request case final id?) computer.client.cancel(id);
    _request = null;
  }

  void _search() {
    final query = widget.query;
    final sessionId = widget.chat?.sessionId;
    final target = (project, sessionId, query, computer.usable, computer.client.ordinary, files);
    if (target == _target) return;
    _target = target;
    _cancel();
    _paths = [];
    _issue = !computer.usable
        ? .offline
        : computer.client.ordinary
        ? .ordinary
        : !files
        ? .upgrade
        : project == null || project!.isEmpty
        ? .project
        : null;
    if (_issue != null || RegExp(r'\s').hasMatch(query)) return;
    final command = SearchFiles(
      sessionId: sessionId,
      projectId: sessionId == null ? project : null,
      query: query,
      limit: 20,
    );
    _typing = Timer(const Duration(milliseconds: 120), () async {
      _typing = null;
      final id = _request = newRequestId();
      try {
        final result = await computer.client.request<FileMatches>(command, requestId: id);
        if (_request == id) _paths = result.paths;
      } on Exception {
        if (_request == id) _issue = .failed;
      }
      if (mounted && _request == id) setState(() => _request = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final computers = AppShell.maybeOf(context)?.widget.computers;
    return ListenableBuilder(
      listenable: computers ?? computer,
      builder: (context, _) => _list(context, computers?.shown ?? computer.all()),
    );
  }

  String? _missed;

  Widget _list(BuildContext context, Iterable<Computer> shown) {
    final s = Strings.of(context);
    final needle = widget.query.toLowerCase();
    final picked = {
      for (final p in widget.input.partners) p.id,
      for (final m in widget.input.mentions)
        if (m.kind == null) m.id,
    };
    final rows = <LookupRow>[];
    for (final p in computer.partners ?? const <Partner>[]) {
      if (picked.contains(p.id) || !p.name.toLowerCase().contains(needle)) continue;
      void pick() => widget.pick('@${p.name}', partner: p);
      rows.add(
        LookupRow(p.id, s.partners, pick, PartnerRow(p, runtime: computer.runtimeById(p.runtimeId), onTap: pick)),
      );
    }

    final selected = {
      for (final m in widget.input.mentions)
        if (m.kind != null) (m.kind, m.id),
    };
    if (computer.todosEnabled && selected.length < maxResourceReferences) {
      final todos =
          computer.todos.values
              .where(
                (t) =>
                    t.status != TodoStatus.completed &&
                    !selected.contains(('todo', t.id)) &&
                    t.title.toLowerCase().contains(needle),
              )
              .toList()
            ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      for (final t in todos) {
        final project = computer.projects.where((p) => p.id == t.projectId).firstOrNull;
        rows.add(
          LookupRow(
            ('todo', t.id),
            s.todos,
            () => widget.pick('@${t.title}', session: SessionMention.resource('todo', t.id, t.title)),
            _entry(context, t.title, [s.todos, project?.name ?? s.workbenchGlobal].join(' · ')),
          ),
        );
      }
      final notes =
          computer.notes.values
              .where((n) => !selected.contains(('note', n.id)) && n.title.toLowerCase().contains(needle))
              .toList()
            ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      for (final n in notes) {
        rows.add(
          LookupRow(
            ('note', n.id),
            s.notes,
            () => widget.pick('@${n.title}', session: SessionMention.resource('note', n.id, n.title)),
            _entry(context, n.title, [s.notes, noteSource(s, n)].join(' · ')),
          ),
        );
      }
    }
    if (computer.artifactsEnabled && selected.length < maxResourceReferences) {
      final artifacts =
          computer.artifacts
              .where((a) => !selected.contains(('artifact', a.id)) && a.title.toLowerCase().contains(needle))
              .toList()
            ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      for (final a in artifacts) {
        final project = computer.projects.where((p) => p.id == a.projectId).firstOrNull;
        rows.add(
          LookupRow(
            ('artifact', a.id),
            s.artifacts,
            () => widget.pick('@${a.title}', session: SessionMention.artifact(a.id, a.title)),
            _entry(context, a.title, '${s.artifacts} · ${project?.name ?? s.noProject} · v${a.latestVersion}'),
          ),
        );
      }
    }

    final candidates = <({Session session, String title, String where, Computer host, String? peer})>[];
    for (final host in [computer, ...shown.where((c) => c != computer)]) {
      final local = host == computer;
      final peer = _peers?[host];
      if (local ? !computer.client.supports((f) => f.sessionCollaboration) : peer == null || !host.usable) continue;
      final sessions = [
        for (final session in host.sessions ?? const <Session>[])
          if (session.kind != SessionKind.subagent &&
              (session.title?.isNotEmpty ?? false) &&
              session.id != widget.chat?.sessionId &&
              !picked.contains(session.id) &&
              (local || host.projects.any((p) => p.id == session.projectId && p.kind != ProjectKind.scratch)) &&
              (session.title!.toLowerCase().contains(needle) || session.id.toLowerCase().contains(needle)))
            session,
      ];
      int active(Session session) => session.updatedAt ?? session.createdAt ?? 0;
      final here = local ? project : null;
      sessions.sort((a, b) {
        if ((a.projectId == here) != (b.projectId == here)) return a.projectId == here ? -1 : 1;
        return active(b).compareTo(active(a));
      });
      for (final session in files ? sessions.take(5) : sessions) {
        candidates.add((
          session: session,
          title: mentionTitle(s, session),
          where: _location(s, host, session),
          host: host,
          peer: peer,
        ));
      }
    }
    final labels = <(String, String), int>{};
    for (final c in candidates) {
      labels.update((c.title, c.where), (n) => n + 1, ifAbsent: () => 1);
    }
    final now = DateTime.now();
    for (final c in candidates) {
      final session = c.session;
      final created = session.createdAt;
      final time = created != null && labels[(c.title, c.where)]! > 1
          ? DateTime.fromMillisecondsSinceEpoch(created).toString().substring(0, 16)
          : session.updatedAt == null
          ? ''
          : shortAgo(session.updatedAt!, now);
      final ref = SessionMention(session.id, c.title, peerId: c.peer);
      rows.add(
        LookupRow(
          (c.host, session.id),
          c.peer == null ? s.tasks : s.mentionRemote(c.host.host.name),
          () => widget.pick('@${c.title}', session: ref),
          _entry(context, c.title, [c.where, if (time.isNotEmpty) time].join(' · ')),
        ),
      );
    }
    for (final path in _paths) {
      final at = path.lastIndexOf('/') + 1;
      rows.add(
        LookupRow(
          ('file', path),
          s.composerFile,
          () => widget.pick(path),
          _entry(context, path.substring(at), path.substring(0, at)),
        ),
      );
    }
    final loading =
        computer.loadingTodos ||
        computer.loadingNotes ||
        computer.loadingArtifacts ||
        _typing != null ||
        _request != null ||
        remote && _peers == null;
    final problem = switch (_issue) {
      .offline => s.lookupOffline,
      .ordinary => s.lookupRelay,
      .upgrade => s.lookupUpgrade,
      .project => s.lookupProject,
      .failed => s.lookupFailed,
      null => _peerError ? s.lookupPeers : null,
    };
    if (!loading && rows.isEmpty && needle.isNotEmpty) _missed = needle;
    final waiting = loading && (_missed == null || !needle.startsWith(_missed!));
    final note = computer.artifactsFailed
        ? s.artifactLoadFailed(computer.host.name)
        : problem ??
              (waiting
                  ? s.lookupBusy
                  : needle.isEmpty
                  ? s.toolNoMatch
                  : null);
    return LookupList(
      key: widget.menu,
      label: computer.todosEnabled
          ? s.mentionWorkbench
          : computer.artifactsEnabled
          ? s.mentionMenuArtifacts
          : s.mentionMenu,
      query: needle,
      rows: rows,
      loading: waiting,
      note: rows.isEmpty ? note : null,
    );
  }

  Widget _entry(BuildContext context, String name, String detail) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        name,
        style: context.sizes.ui(context.colors.textPrimary, weight: FontWeight.w600),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      if (detail.isNotEmpty)
        Text(
          detail,
          style: context.sizes.meta(context.colors.textSecondary),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
    ],
  );
}

String _location(Strings s, Computer host, Session session) {
  String? project(String id) =>
      host.projects.where((p) => p.id == id && p.kind != ProjectKind.scratch).firstOrNull?.name;
  final topic = session.topicOf;
  final domo = host.coordinates(session);
  final from = session.delegatedFrom;
  final parent = from == null ? null : host.find(from.sessionId)?.session;
  return [
    if (topic != null)
      s.mentionTopic(mentionTitle(s, host.find(topic, on: host)?.session))
    else if (domo)
      'Domo'
    else
      project(session.projectId) ?? s.noProject,
    if (parent != null)
      s.mentionFrom(mentionTitle(s, parent))
    else if (domo)
      for (final plugin in session.plugins!) ...[
        for (final id in plugin.projectIds ?? const <String>[]) ?project(id),
        for (final remote in plugin.remoteProjects ?? const <ManagedRemoteProject>[]) ?remote.name,
      ],
  ].join(' · ');
}
