import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/todos.dart';
import 'app_shell.dart';
import 'artifacts_page.dart';
import 'card.dart';
import 'fold.dart';
import 'line_icon.dart';
import 'note_reader.dart';
import 'note_sheet.dart';
import 'project_face.dart';
import 'round_button.dart';
import 'section.dart';
import 'segments.dart';
import 'session_links.dart';
import 'theme.dart';
import 'todo_sheet.dart';
import 'wall.dart';

enum _Tab { todos, notes, artifacts }

enum _Wall { all, notes, artifacts }

typedef NoteTarget = ({Computer? computer, String id});

void openNote(BuildContext context, Computers computers, Computer? computer, String id) {
  final state = context.findAncestorStateOfType<_WorkbenchPageState>();
  final page = WorkbenchPage(computers, reading: (computer: computer, id: id), project: state?._project);
  // 从消息流进入时切到工作台宽度，横屏不再保留对话侧栏。
  if (state == null && AppShell.maybeOf(context) != null) {
    AppShell.open(context, page);
  } else {
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
  }
}

typedef _Entry = ({Computer? computer, TodoSummary todo, PendingTodo? pending});

class WorkbenchPage extends StatefulWidget {
  const WorkbenchPage(this.computers, {this.reading, this.project, super.key});
  final NoteTarget? reading;
  final String? project;
  final Computers computers;

  @override
  State<WorkbenchPage> createState() => _WorkbenchPageState();
}

class _WorkbenchPageState extends State<WorkbenchPage> {
  Computers get computers => widget.computers;
  late _Tab _tab = computers.todoHosts.isNotEmpty || computers.pendingTodos.isNotEmpty
      ? _Tab.todos
      : computers.pendingNotes.isNotEmpty
      ? _Tab.notes
      : _Tab.artifacts;
  _Wall _wall = _Wall.all;
  final _reader = GlobalKey();
  bool _quadrants = false;
  bool _completed = false;
  bool _expanded = false;
  late String? _project = widget.project;
  String? _search;

  void _add() => showTodoSheet(context, computers);
  void _addNote() => showNoteSheet(context, computers);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: computers,
    builder: (context, _) {
      final split = AppShell.splitOf(context);
      final size = MediaQuery.sizeOf(context);
      final portrait = !split && size.width >= 680 && size.height >= size.width;
      final phone = !portrait && !split;
      final s = Strings.of(context);
      final colors = context.colors;
      final hosts = computers.shown.where((c) => c.canRecordTodo || c.hasArtifactList);
      final projects = workbenchProjects(computers.shown);
      final filter = _project == '' || projects.containsKey(_project) ? _project : null;
      final query = _search?.trim().toLowerCase() ?? '';
      bool matches(Computer? c, String? id, String text) {
        if (!text.toLowerCase().contains(query)) return false;
        if (filter == null) return true;
        final p = c == null ? null : projectOf(c, id);
        final key = p == null ? '' : projectKey(c!, p);
        return filter == key;
      }

      final rows =
          <_Entry>[
                for (final c in hosts)
                  for (final t in c.todos.values) (computer: c, todo: t, pending: null),
                for (final item in computers.pendingTodos)
                  (
                    computer: computers.all.where((c) => c.host.id == item.host).firstOrNull,
                    todo: item.summary,
                    pending: item,
                  ),
              ]
              .where(
                (e) =>
                    (e.pending == null || e.computer?.todos.containsKey(e.todo.id) != true) &&
                    matches(e.computer, e.todo.projectId, '${e.todo.title}\n${e.todo.description ?? ''}'),
              )
              .toList()
            ..sort((a, b) => b.todo.createdAt.compareTo(a.todo.createdAt));
      final reading = widget.reading;
      final queued = {for (final item in computers.pendingNotes) (item.host, item.id): item};
      Widget reader(NoteTarget target) {
        final c = target.computer;
        final pending = c == null
            ? queued.values.where((item) => item.id == target.id).firstOrNull
            : queued[(c.host.id, target.id)];
        final note = c?.notes[target.id] ?? pending?.summary;
        if (note == null) {
          return Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: RoundButton(LineIcons.caretLeft, label: s.back, onPressed: () => Navigator.pop(context)),
              ),
              if (c?.loadingNotes == true)
                const LinearProgressIndicator()
              else
                _empty(c?.todosEnabled == true ? s.noteMissing : s.noteReadOffline),
            ],
          );
        }
        return NoteReader(computers, c, note, pending: pending, split: split, filter: filter, key: _reader);
      }

      if (reading != null && !split) {
        return Scaffold(
          body: Wall(
            child: SafeArea(
              child: Padding(padding: const EdgeInsets.all(8), child: reader(reading)),
            ),
          ),
        );
      }
      final filtered = query.isNotEmpty || filter != null;
      final add = computers.todoHosts.isNotEmpty;
      final busy = hosts.any((c) => c.loadingTodos || c.loadingNotes || c.loadingArtifacts);
      final cards = <(int, Widget)>[];
      final showNotes = phone ? _tab == _Tab.notes : _wall != _Wall.artifacts;
      final showArtifacts = phone ? _tab == _Tab.artifacts : _wall != _Wall.notes;
      void addCard(Computer? c, NoteSummary note, PendingNote? pending) {
        if (filter == '' && note.projects.isNotEmpty) return;
        if (filter != null &&
            filter.isNotEmpty &&
            !note.projects.any((ref) {
              final pair = resolveProject(computers, ref);
              return pair != null && pair.$2 != null && projectKey(pair.$1, pair.$2!) == filter;
            })) {
          return;
        }
        if (query.isNotEmpty &&
            ![
              note.title,
              ?note.summary,
              ?note.author,
              ?note.site,
              ?note.url,
            ].any((v) => v.toLowerCase().contains(query))) {
          return;
        }
        cards.add((note.updatedAt, _NoteCard(computers, c, note, pending)));
      }

      if (reading == null) {
        for (final c in hosts) {
          if (showArtifacts) {
            for (final a in c.artifacts) {
              if (matches(c, a.projectId, a.title)) cards.add((a.updatedAt, ArtifactTile(c, a)));
            }
          }
          if (showNotes) {
            for (final n in c.notes.values) {
              addCard(c, n, queued[(c.host.id, n.id)]);
            }
          }
        }
        if (showNotes) {
          for (final item in queued.values) {
            final c = computers.all.where((c) => c.host.id == item.host).firstOrNull;
            if (c?.notes.containsKey(item.id) != true) addCard(c, item.summary, item);
          }
        }
        cards.sort((a, b) => b.$1.compareTo(a.$1));
      }

      Widget content(double width) {
        final left = _quadrants && reading == null ? (width * .58).clamp(332.0, 640.0) : 332.0;
        final wallWidth = split ? width - left : width;
        final todos = _todos(rows, portrait, split, filtered, add, portrait || split && left >= 500);
        final empty = filtered
            ? s.workbenchEmpty
            : showNotes && showArtifacts
            ? s.noteWallEmpty
            : showNotes
            ? s.noteEmpty
            : s.artifactEmpty;
        final wall = <Widget>[
          if (!phone)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    Flexible(child: Text(s.noteAndArtifacts, style: context.sizes.title(colors.textPrimary))),
                    Text('${cards.length}', style: context.sizes.meta(colors.textSecondary)),
                  ],
                ),
                if (add)
                  TextButton.icon(onPressed: _addNote, icon: const LineIcon(LineIcons.plus), label: Text(s.noteAdd)),
                SizedBox(
                  width: 216,
                  child: Segments(
                    {_Wall.all: s.workbenchAll, _Wall.notes: s.notes, _Wall.artifacts: s.artifacts},
                    selected: _wall,
                    onChanged: (v) => setState(() => _wall = v),
                  ),
                ),
              ],
            ),
          if (!phone) const SizedBox(height: 10),
          if (cards.isEmpty && !busy) _empty(empty),
          ..._columns([
            for (final (_, card) in cards) card,
          ], phone ? (showNotes ? 2 : 1) : (wallWidth ~/ 210).clamp(1, 4)),
        ];
        Widget list(List<Widget> children, {bool fab = false}) =>
            ListView(primary: !split, padding: EdgeInsets.fromLTRB(14, 8, 14, fab ? 88 : 20), children: children);
        if (split) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: left, child: list(todos)),
              Expanded(
                child: reading == null ? list(wall) : Padding(padding: const EdgeInsets.all(8), child: reader(reading)),
              ),
            ],
          );
        }
        if (portrait) return list([...todos, const SizedBox(height: 16), ...wall]);
        return _tab == _Tab.todos ? list(todos, fab: add) : list(wall, fab: add && showNotes);
      }

      return Scaffold(
        body: Wall(
          shown: !split,
          child: SafeArea(
            child: Column(
              children: [
                _header(phone, projects, filter),
                if (busy) LinearProgressIndicator(color: colors.accent),
                for (final c in hosts) ...[
                  if (c.canRecordTodo && !c.todosEnabled || c.hasArtifactList && !c.artifactsEnabled)
                    Text(s.workbenchReadOnly(workbenchName(s, c)), style: context.sizes.meta(colors.textSecondary)),
                  if (c.todosFailed)
                    TextButton(
                      onPressed: c.refreshTodos,
                      child: Text('${s.todoFailed(workbenchName(s, c))} · ${s.retry}'),
                    ),
                  if (c.notesFailed)
                    TextButton(
                      onPressed: c.refreshNotes,
                      child: Text('${s.noteFailed(workbenchName(s, c))} · ${s.retry}'),
                    ),
                  if (c.artifactsFailed)
                    TextButton(
                      onPressed: c.refreshArtifacts,
                      child: Text('${s.artifactLoadFailed(workbenchName(s, c))} · ${s.retry}'),
                    ),
                ],
                Expanded(child: LayoutBuilder(builder: (_, box) => content(box.maxWidth))),
              ],
            ),
          ),
        ),
        floatingActionButton: phone && _tab != _Tab.artifacts && add
            ? DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: colors.shadow2),
                child: IconButton(
                  onPressed: _tab == _Tab.notes ? _addNote : _add,
                  tooltip: _tab == _Tab.notes ? s.noteHint : s.todoHint,
                  icon: const LineIcon(LineIcons.plus),
                  style: IconButton.styleFrom(
                    fixedSize: const Size.square(56),
                    foregroundColor: colors.accentText,
                    backgroundColor: colors.accent,
                  ),
                ),
              )
            : null,
      );
    },
  );

  Widget _header(bool phone, Map<String, TodoTarget> projects, String? filter) {
    final s = Strings.of(context);
    final colors = context.colors;
    final name = filter == '' ? s.workbenchGlobal : projects[filter]?.$2?.name ?? s.artifactAllProjects;
    void showFilter() => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => StatefulBuilder(
        builder: (context, refresh) {
          Widget option(String? key, String title, [Widget? face]) => TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(44, 44),
              foregroundColor: key == filter ? colors.accentText : colors.textBody,
              backgroundColor: key == filter ? colors.accent : colors.selected,
            ),
            onPressed: () {
              setState(() => _project = key);
              Navigator.pop(sheet);
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                ?face,
                Flexible(child: Text(title)),
              ],
            ),
          );
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  if (phone && _tab == _Tab.todos)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(s.todoQuadrants),
                      value: _quadrants,
                      onChanged: (v) {
                        setState(() => _quadrants = v);
                        refresh(() {});
                      },
                    ),
                  Text(s.workbenchOnly, style: context.sizes.meta(colors.textSecondary)),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      option(null, s.workbenchAll),
                      option('', s.workbenchGlobal),
                      for (final MapEntry(key: key, value: (c, p)) in projects.entries)
                        option(key, p!.name, ProjectFace(p, size: 18, image: c.imageOf(p))),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Row(
        children: [
          if (widget.reading == null && AppShell.backOf(context))
            RoundButton(LineIcons.caretLeft, label: s.back, plain: true, onPressed: () => Navigator.maybePop(context)),
          if (_search != null)
            Expanded(
              child: TextField(
                autofocus: true,
                style: context.sizes.input(context.sizes.ui(colors.textPrimary)),
                decoration: colors.inputDecoration(hint: s.search, fill: colors.panelInput, radius: TenonRadius.full),
                onChanged: (text) => setState(() => _search = text),
              ),
            )
          else if (phone) ...[
            Expanded(
              child: Segments(
                {_Tab.todos: s.todos, _Tab.notes: s.notes, _Tab.artifacts: s.artifacts},
                selected: _tab,
                onChanged: (v) => setState(() => _tab = v),
              ),
            ),
            RoundButton(
              LineIcons.slidersHorizontal,
              label: filter == null ? s.workbenchFilter : name,
              plain: filter == null && (_tab != _Tab.todos || !_quadrants),
              onPressed: showFilter,
            ),
          ] else ...[
            const SizedBox(width: 12),
            PageTitle(s.workbench),
            const SizedBox(width: 16),
            Flexible(
              child: TextButton(
                onPressed: showFilter,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    const LineIcon(LineIcons.caretDown),
                  ],
                ),
              ),
            ),
            const Spacer(),
          ],
          RoundButton(
            _search == null ? LineIcons.magnifyingGlass : LineIcons.x,
            label: _search == null ? s.search : s.back,
            plain: true,
            onPressed: () => setState(() => _search = _search == null ? '' : null),
          ),
        ],
      ),
    );
  }

  Widget _empty(String text) => Padding(
    padding: const EdgeInsets.all(24),
    child: Center(child: Text(text, style: context.sizes.ui(context.colors.textSecondary))),
  );

  Widget _heading(String text, int count, [List<Widget> actions = const []]) => SizedBox(
    height: 52,
    child: Row(
      spacing: 8,
      children: [
        Flexible(
          child: Text(text, style: context.sizes.title(context.colors.textPrimary), overflow: TextOverflow.ellipsis),
        ),
        Text('$count', style: context.sizes.meta(context.colors.textSecondary)),
        const Spacer(),
        ...actions,
      ],
    ),
  );

  Iterable<Widget> _columns(List<Widget> items, int count) sync* {
    for (int i = 0; i < items.length; i += count) {
      yield Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            for (int j = i; j < i + count; j++) Expanded(child: j < items.length ? items[j] : const SizedBox()),
          ],
        ),
      );
    }
  }

  List<Widget> _todos(List<_Entry> entries, bool portrait, bool split, bool filtered, bool add, bool twoColumns) {
    final s = Strings.of(context);
    final colors = context.colors;
    final reading = widget.reading;
    bool related(_Entry e) =>
        reading != null &&
        e.computer?.device(e.todo.note?.deviceId) == reading.computer &&
        e.todo.note?.id == reading.id;
    final linked = entries.where(related).toList();
    final finished = linked.where((e) => e.todo.status == TodoStatus.completed).length;
    final others = entries.where((e) => !related(e));
    final doing = others.where((e) => e.todo.status == TodoStatus.inProgress).toList();
    final pending = others.where((e) => e.todo.status == TodoStatus.pending).toList();
    final done = others.where((e) => e.todo.status == TodoStatus.completed).toList();
    final more = portrait && !_expanded && !_quadrants && !filtered && pending.length > 6;
    Widget row(_Entry e) => _TodoRow(computers, e);
    Widget view(bool grid) => RoundButton(
      grid ? LineIcons.table : LineIcons.listBullets,
      plain: grid != _quadrants,
      label: grid ? s.todoQuadrants : s.todoList,
      onPressed: () => setState(() => _quadrants = grid),
    );
    Widget group(TodoQuadrant? q) => CardBox(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(quadrantLabel(s, q), style: context.sizes.ui(colors.textSecondary)),
          ),
          for (final e in pending)
            if (e.todo.quadrant == q) row(e),
        ],
      ),
    );
    return [
      if (split && add) TodoCapture(computers),
      if (portrait || split)
        _heading(s.todos, doing.length + pending.length + linked.length - finished, [
          if (portrait && add)
            TextButton.icon(onPressed: _add, icon: const LineIcon(LineIcons.plus), label: Text(s.todoAdd)),
          view(false),
          view(true),
        ]),
      if (entries.isEmpty) _empty(filtered ? s.workbenchEmpty : s.todoEmpty),
      if (linked.isNotEmpty)
        CardBox(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.noteRelated, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
              Text(s.noteProgress(finished, linked.length - finished), style: context.sizes.meta(colors.textSecondary)),
              ...linked.map(row),
            ],
          ),
        ),
      if (doing.isNotEmpty) ...[
        if (split) _heading(s.todoDoing, doing.length),
        CardBox(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(children: doing.map(row).toList()),
        ),
        const SizedBox(height: 8),
      ],
      if (_quadrants && pending.isNotEmpty) ...[
        ..._columns(TodoQuadrant.values.map(group).toList(), twoColumns ? 2 : 1),
        if (pending.any((e) => e.todo.quadrant == null)) group(null),
      ] else if (portrait) ...[
        ..._columns([
          for (final e in pending.take(more ? 6 : pending.length))
            CardBox(padding: const EdgeInsets.all(8), child: row(e)),
        ], 2),
        if (more)
          TextButton(onPressed: () => setState(() => _expanded = true), child: Text(s.todoMore(pending.length - 6))),
      ] else ...[
        if (split && pending.isNotEmpty) _heading(s.todoPending, pending.length),
        for (final e in pending) row(e),
      ],
      if (done.isNotEmpty) ...[
        TextButton(
          onPressed: () => setState(() => _completed = !_completed),
          child: Row(
            children: [
              Text('${s.todoCompleted}  ${done.length}', style: context.sizes.ui(colors.textSecondary)),
              const Spacer(),
              FoldCaret(_completed, size: context.sizes.icon),
            ],
          ),
        ),
        Fold(
          open: _completed,
          builder: (_) => Column(children: done.map(row).toList()),
        ),
      ],
    ];
  }
}

class _TodoRow extends StatelessWidget {
  const _TodoRow(this.computers, this.entry);
  final Computers computers;
  final _Entry entry;

  @override
  Widget build(BuildContext context) {
    final (:computer, :todo, :pending) = entry;
    final s = Strings.of(context);
    final colors = context.colors;
    final noteHost = computer?.device(todo.note?.deviceId);
    final done = todo.status == TodoStatus.completed;
    final project = computer == null ? null : projectOf(computer, todo.projectId);
    final writable = pending == null && computer?.todosEnabled == true;
    final detail = [
      if (pending != null) s.todoQueued,
      if (computer == null && pending != null) s.todoRemoved(pending.name),
      ?computers.todoOutbox.errors[todo.id],
      if (todo.status == TodoStatus.inProgress) s.todoDoing,
      if (todo.dueDate case final due?) s.todoBy(DateFormat.MMMd(s.localeName).format(DateTime.parse(due))),
    ];
    return InkWell(
      onTap: () => showTodoSheet(context, computers, computer: computer, todo: todo, pending: pending),
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors['wall.line'])),
        ),
        constraints: const BoxConstraints(minHeight: 52),
        child: Row(
          children: [
            RoundButton(
              done ? LineIcons.checkCircle : LineIcons.circle,
              plain: true,
              label: done ? s.todoUndo : s.todoComplete,
              onPressed: !writable
                  ? null
                  : () async {
                      try {
                        await computer!.writeTodo(
                          UpdateTodo(todoId: todo.id, status: done ? TodoStatus.pending : TodoStatus.completed),
                        );
                      } on Exception catch (error) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.changeFailed('$error'))));
                        }
                      }
                    },
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TodoText(
                      todo.title,
                      style: context.sizes
                          .body(done ? colors.textSecondary : colors.textBody)
                          .copyWith(decoration: done ? TextDecoration.lineThrough : null),
                    ),
                    if (todo.note case final note?)
                      TextButton.icon(
                        onPressed: noteHost == null ? null : () => openNote(context, computers, noteHost, note.id),
                        icon: const LineIcon(LineIcons.article, size: 16),
                        label: Text(
                          [
                            noteHost?.notes[note.id]?.title ?? note.title,
                            if (noteHost != computer) noteHost?.host.name ?? s.otherComputer,
                          ].join(' · '),
                          style: context.sizes.meta(colors.link),
                        ),
                      ),
                    if (detail.isNotEmpty)
                      Text(
                        detail.join(' · '),
                        style: context.sizes.meta(pending == null ? colors.textSecondary : colors.waiting),
                      ),
                  ],
                ),
              ),
            ),
            if (todo.quadrant case final q?) Padding(padding: const EdgeInsets.only(left: 8), child: QuadrantMark(q)),
            if (project != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Tooltip(
                  message: project.name,
                  child: ProjectFace(project, size: 18, image: computer!.imageOf(project)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard(this.computers, this.computer, this.note, this.pending);
  final Computers computers;
  final Computer? computer;
  final NoteSummary note;
  final PendingNote? pending;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = context.colors;
    final c = computer;
    final count = computers.shown.fold<int>(
      0,
      (sum, host) =>
          sum + host.todos.values.where((t) => t.note?.id == note.id && host.device(t.note?.deviceId) == c).length,
    );
    final source = noteSource(s, note);
    var summary = note.summary ?? '';
    if (note.kind == NoteKind.markdown && summary.startsWith(note.title)) {
      summary = summary.substring(note.title.length).trimLeft();
    }
    final faces = <Widget>[
      for (final ref in note.projects.take(3))
        if (resolveProject(computers, ref) case (final host, final p?))
          Tooltip(
            message: p.name,
            child: ProjectFace(p, size: 18, image: host.imageOf(p)),
          ),
    ];
    return CardBox(
      child: InkWell(
        onTap: () => openNote(context, computers, c, note.id),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (note.coverPath case final path? when c != null && c.todosEnabled)
              AspectRatio(
                aspectRatio: 16 / 9,
                child: NoteImage(c, path, noteId: note.id, cover: true, version: note.updatedAt),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Text(
                    note.title,
                    style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (summary.isNotEmpty)
                    Text(
                      summary,
                      style: context.sizes.meta(colors.textSecondary),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (pending != null) Text(s.todoQueued, style: context.sizes.meta(colors.waiting)),
                  if (count > 0) Text(s.noteTodos(count), style: context.sizes.meta(colors.textSecondary)),
                  Row(
                    spacing: 4,
                    children: [
                      Expanded(
                        child: Text(
                          source,
                          style: context.sizes.meta(colors.textTertiary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ...faces,
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
