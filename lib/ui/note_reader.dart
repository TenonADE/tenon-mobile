import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/artifact_files.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/notes.dart';
import '../state/todos.dart';
import 'action_sheet.dart';
import 'app_shell.dart';
import 'card.dart';
import 'confirm.dart';
import 'line_icon.dart';
import 'markdown.dart';
import 'new_task_page.dart';
import 'project_face.dart';
import 'question_card.dart';
import 'round_button.dart';
import 'session_links.dart';
import 'theme.dart';

class NoteImage extends StatefulWidget {
  NoteImage(this.computer, this.path, {this.noteId, this.draftId, this.cover = false, int? version})
    : super(key: ValueKey((computer, noteId, draftId, path, version)));
  final Computer computer;
  final String path;
  final String? noteId;
  final String? draftId;
  final bool cover;

  @override
  State<NoteImage> createState() => _NoteImageState();
}

class _NoteImageState extends State<NoteImage> {
  late final _file = readNoteImage(widget.computer.client, widget.path, noteId: widget.noteId, draftId: widget.draftId);

  @override
  Widget build(BuildContext context) {
    final broken = LineIcon(LineIcons.imageBroken, semanticLabel: Strings.of(context).noteImageFailed);
    return FutureBuilder(
      future: _file,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Center(child: broken);
        final file = snapshot.data;
        if (file == null) return ColoredBox(color: context.colors.field, child: const SizedBox(height: 44));
        if (!file.mimeType.startsWith('image/')) return broken;
        return Image.memory(
          file.bytes,
          fit: widget.cover ? BoxFit.cover : BoxFit.contain,
          errorBuilder: (_, _, _) => broken,
        );
      },
    );
  }
}

TodoTarget? resolveProject(Computers computers, WorkbenchProject ref) {
  final c = computers.all.where((c) => c.host.deviceId == ref.deviceId).firstOrNull;
  return c == null ? null : (c, projectOf(c, ref.projectId));
}

class NoteReader extends StatefulWidget {
  const NoteReader(
    this.computers,
    this.computer,
    this.note, {
    required this.pending,
    required this.split,
    this.filter,
    this.preview = false,
    super.key,
  });
  final Computers computers;
  final Computer? computer;
  final NoteSummary note;
  final PendingNote? pending;
  final bool split;
  final String? filter;
  final bool preview;

  @override
  State<NoteReader> createState() => _NoteReaderState();
}

class _NoteReaderState extends State<NoteReader> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  bool _editing = false;
  late String _originalTitle;
  bool _busy = false;
  String? _error;
  String? _markdown;
  List<String> _blocks = [];
  int? _version;
  int _request = 0;
  bool _loading = false;
  bool _failed = false;
  bool get _online => widget.computer?.todosEnabled == true;
  bool get _writable => _online && widget.pending == null;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(NoteReader old) {
    super.didUpdateWidget(old);
    if (!_editing && _writable && _version != widget.note.updatedAt) _read();
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _show(String text) {
    _markdown = text;
    _blocks = text.isEmpty ? [] : markdownSections(text);
  }

  Future<void> _read() async {
    if (widget.pending case final item?) {
      _show(item.command.markdown ?? '');
      return;
    }
    if (!_online) return;
    _version = widget.computer!.notes[widget.note.id]?.updatedAt;
    final request = ++_request;
    _loading = true;
    _failed = false;
    try {
      final result = await widget.computer!.client.request<NoteDetailResult>(GetNote(noteId: widget.note.id));
      if (mounted && _request == request) _show(result.note.markdown);
    } on Exception {
      if (mounted && _request == request) {
        _failed = true;
        if (!_online) _version = null;
      }
    } finally {
      if (mounted && _request == request) setState(() => _loading = false);
    }
  }

  Future<void> _run(Future<void> Function() change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await change();
    } on Exception catch (error) {
      if (mounted) _error = Strings.of(context).changeFailed('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    final text = _body.text;
    if (title.isEmpty || title.runes.length > 200 || text.runes.length > 131072) {
      setState(() => _error = Strings.of(context).noteLimit);
      return;
    }
    final note = widget.note;
    await _run(() async {
      if (title != _originalTitle || text != _markdown) {
        await widget.computer!.writeNote(
          UpdateNote(
            noteId: note.id,
            title: title == _originalTitle ? null : title,
            markdown: text == _markdown ? null : text,
          ),
        );
      }
      if (!mounted) return;
      _editing = false;
      _read();
    });
  }

  Future<void> _delete() async {
    final s = Strings.of(context);
    final pending = widget.pending != null;
    final action = pending ? s.noteDiscard : s.noteDelete;
    if (await showConfirm(
              context,
              title: action,
              body: pending ? s.noteDiscardPrompt : s.noteDeletePrompt(widget.note.title),
              action: action,
              danger: true,
            ) !=
            true ||
        !mounted) {
      return;
    }
    await _run(() async {
      if (pending) {
        await widget.computers.todoOutbox.discard(widget.note.id);
      } else {
        await widget.computer!.deleteNote(widget.note.id);
      }
      if (mounted) Navigator.pop(context);
    });
  }

  void _projects(List<WorkbenchProject> projects) => _run(() async {
    await widget.computer!.writeNote(UpdateNote(noteId: widget.note.id, projects: projects));
  });

  void _talk({String? prompt}) => _run(() async {
    final source = widget.computer!;
    final note = widget.note;
    final (computer, project) = await noteTarget(source, note, widget.computers.shown, widget.filter);
    if (!mounted || !ModalRoute.of(context)!.isCurrent || !_writable) return;
    AppShell.open(
      context,
      NewTaskPage(
        widget.computers,
        computer: computer,
        projectId: project?.id,
        noProject: project == null,
        card: source.resource('note', note.id, note.title, pinned: true),
        prompt: prompt,
      ),
    );
  });

  Widget _details() {
    final s = Strings.of(context);
    final note = widget.note;
    final colors = context.colors;
    final projects = note.projects;
    final choices = workbenchProjects(widget.computers.shown);
    for (final ref in projects) {
      if (resolveProject(widget.computers, ref) case (final c, final p?)) choices.remove(projectKey(c, p));
    }
    final sessions = [...note.sessions]..sort((a, b) => b.usedAt.compareTo(a.usedAt));
    final style = context.sizes.ui(colors.textSecondary);
    Widget project(WorkbenchProject ref) {
      final pair = resolveProject(widget.computers, ref);
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (pair case (final c, final p?)) ProjectFace(p, size: 20, image: c.imageOf(p)),
          Flexible(child: Text(pair?.$2?.name ?? ref.name, style: context.sizes.ui(colors.textBody))),
          if (_writable)
            RoundButton(
              LineIcons.xCircle,
              label: '${s.remove} ${ref.name}',
              plain: true,
              onPressed: () => _projects([...projects]..remove(ref)),
            ),
        ],
      );
    }

    Widget chat(WorkbenchSession ref) {
      final c = widget.computers.all.where((c) => c.host.deviceId == ref.deviceId).firstOrNull;
      final session = c?.sessions?.where((t) => t.id == ref.sessionId).firstOrNull;
      final open = c != null && c.usable;
      final name = c == null ? s.otherComputer : workbenchName(s, c);
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(ref.title, style: context.sizes.ui(open ? colors.link : colors.textSecondary)),
        subtitle: !open
            ? Text(s.resourceOffline(name))
            : c != widget.computer
            ? Text(name)
            : null,
        trailing: Text(
          DateFormat.MMMd(s.localeName).format(DateTime.fromMillisecondsSinceEpoch(ref.usedAt)),
          style: context.sizes.meta(colors.textTertiary),
        ),
        onTap: open ? () => SessionLink.open(context, c, ref.sessionId, session) : null,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        const Divider(),
        Text(s.noteProjects, style: style),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (projects.isEmpty) Text(s.workbenchGlobal, style: style),
            for (final ref in projects) project(ref),
            if (_writable && projects.length < 64 && choices.isNotEmpty)
              RoundButton(
                LineIcons.plus,
                label: s.addProject,
                onPressed: () => showActionSheet(context, s.noteProjects, [
                  for (final (c, p) in choices.values)
                    SheetItem(
                      p!.name,
                      leading: ProjectFace(p, size: 20, image: c.imageOf(p)),
                      note: widget.computers.all.length > 1 ? c.host.name : null,
                      onTap: () => _projects([...widget.note.projects, noteProject(c, p)]),
                    ),
                ]),
              ),
          ],
        ),
        Text(s.noteSessions, style: style),
        if (sessions.isEmpty) Text(s.noteNoSessions, style: context.sizes.meta(colors.textTertiary)),
        for (final ref in sessions) chat(ref),
        if (widget.pending == null)
          Text(
            [
              s.noteImages(note.imageCount),
              if (widget.computers.all.length > 1) s.noteStored(widget.computer!.host.name),
            ].join(' · '),
            style: style,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final note = widget.note;
    final c = widget.computer;
    final box = widget.computers.todoOutbox;
    final colors = context.colors;
    final pending = widget.pending;
    final url = safeUrl(note.url ?? '');
    final title = context.sizes.page(colors.textPrimary);
    final meta = context.sizes.meta(colors.textSecondary);
    final byline = [?note.author, ?note.publishedDate, if (note.site != url?.host) ?note.site].join(' · ');
    final canEdit = _writable && !_loading && !_failed && _markdown != null;
    final bar = Row(
      children: [
        if (!widget.preview)
          RoundButton(LineIcons.caretLeft, label: s.back, plain: true, onPressed: () => Navigator.pop(context)),
        Expanded(
          child: Text(
            widget.preview
                ? s.notes
                : widget.split
                ? s.noteAndArtifacts
                : s.notes,
            style: context.sizes.ui(colors.textSecondary),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (_editing) ...[
          TextButton(
            onPressed: () => setState(() {
              _editing = false;
              _error = null;
              _read();
            }),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(onPressed: _writable ? _save : null, child: Text(s.save)),
        ] else ...[
          if (url != null)
            RoundButton(
              LineIcons.linkSimple,
              label: s.noteOriginal,
              plain: true,
              onPressed: () => openUrl(url, s, ScaffoldMessenger.of(context)),
            ),
          if (canEdit && !widget.preview)
            RoundButton(
              LineIcons.pencilSimple,
              label: s.noteEdit,
              plain: true,
              onPressed: () => setState(() {
                _title.text = _originalTitle = note.title;
                _body.text = _markdown!;
                _editing = true;
              }),
            ),
          if (!widget.preview && (_writable || pending != null && !box.sending.contains(note.id)))
            RoundButton(
              LineIcons.trash,
              label: pending == null ? s.noteDelete : s.noteDiscard,
              plain: true,
              onPressed: _delete,
            ),
        ],
      ],
    );
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(note.title, style: title),
        if (byline.isNotEmpty) Text(byline, style: meta),
        if (url != null)
          TextButton(
            onPressed: () => openUrl(url, s, ScaffoldMessenger.of(context)),
            child: Text(note.kind == NoteKind.url ? note.url! : url.host),
          ),
        if (pending != null) ...[
          Text(c == null ? s.todoRemoved(pending.name) : s.noteQueued, style: context.sizes.meta(colors.waiting)),
          if (box.errors[note.id] case final error?) Text(error, style: context.sizes.meta(colors.error)),
          if (_online && !box.sending.contains(note.id))
            TextButton(onPressed: () => box.send(c!), child: Text(s.retry)),
        ],
        if (!_online && pending == null) ...[
          Text(s.workbenchReadOnly(workbenchName(s, c!)), style: meta),
          if (_markdown == null && note.kind != NoteKind.url) ...[
            if (note.summary case final summary?) Text(summary, style: meta),
            Text(s.noteReadOffline, style: meta),
          ],
        ],
        if (_loading) const LinearProgressIndicator(),
        if (_failed && _online)
          TextButton(
            onPressed: () => setState(() {
              _read();
            }),
            child: Text('${s.noteFailed(workbenchName(s, c!))} · ${s.retry}'),
          ),
      ],
    );
    return AbsorbPointer(
      absorbing: _busy,
      child: CardBox(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            bar,
            if (_error != null) Text(_error!, style: context.sizes.meta(colors.error)),
            Expanded(
              child: _editing
                  ? Column(
                      spacing: 10,
                      children: [
                        TextField(
                          controller: _title,
                          style: context.sizes.input(title),
                          maxLines: 2,
                          minLines: 1,
                          decoration: colors.inputDecoration(hint: s.todoTitle),
                        ),
                        Expanded(
                          child: TextField(
                            controller: _body,
                            style: context.sizes.input(context.sizes.body(colors.textBody)),
                            expands: true,
                            maxLines: null,
                            textAlignVertical: TextAlignVertical.top,
                            decoration: colors.inputDecoration(hint: s.noteBody),
                          ),
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
                      itemCount: _blocks.length + (widget.preview ? 1 : 2),
                      itemBuilder: (context, i) {
                        if (i == 0) return header;
                        if (i == _blocks.length + 1) return _details();
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: MarkdownText(
                            _blocks[i - 1],
                            key: ValueKey((note.updatedAt, _online, i)),
                            foreign: true,
                            noteImage: (path) => _online && pending == null
                                ? NoteImage(c!, path, noteId: note.id, version: note.updatedAt)
                                : LineIcon(LineIcons.imageBroken, semanticLabel: s.noteReadOffline),
                          ),
                        );
                      },
                    ),
            ),
            if (!_editing && !widget.preview && _writable)
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
                    onPressed: _talk,
                    icon: const LineIcon(LineIcons.chatCircle),
                    label: Text(s.noteTalk),
                  ),
                  TextButton(
                    onPressed: () => _talk(prompt: s.noteTodosPrompt),
                    child: Text(s.noteToTodos),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
