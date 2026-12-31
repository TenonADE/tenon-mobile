import 'package:flutter/gestures.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/notes.dart';
import '../state/todos.dart';
import 'action_sheet.dart';
import 'app_shell.dart';
import 'card.dart';
import 'confirm.dart';
import 'fold.dart';
import 'line_icon.dart';
import 'new_task_page.dart';
import 'note_sheet.dart';
import 'place_icon.dart';
import 'project_face.dart';
import 'question_card.dart';
import 'round_button.dart';
import 'session_page.dart';
import 'session_links.dart';
import 'theme.dart';
import 'html_run_page.dart';

String quadrantLabel(Strings s, TodoQuadrant? q) => switch (q) {
  TodoQuadrant.importantUrgent => s.todoQ1,
  TodoQuadrant.importantNotUrgent => s.todoQ2,
  TodoQuadrant.notImportantUrgent => s.todoQ3,
  TodoQuadrant.notImportantNotUrgent => s.todoQ4,
  null => s.todoUnsorted,
};

class QuadrantMark extends StatelessWidget {
  const QuadrantMark(this.value, {super.key});
  final TodoQuadrant value;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: quadrantLabel(Strings.of(context), value),
    child: SizedBox.square(
      dimension: 14,
      child: Wrap(
        spacing: 2,
        runSpacing: 2,
        children: [
          for (final q in TodoQuadrant.values)
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: q == value ? context.colors.textBody : context.colors.borderSubtle,
                borderRadius: TenonRadius.sm,
              ),
            ),
        ],
      ),
    ),
  );
}

/// 这里只认网址，不解析 Markdown 或加载远程资源。
class TodoText extends StatefulWidget {
  const TodoText(this.text, {required this.style, this.onSaveLink, super.key});
  final ValueChanged<String>? onSaveLink;
  final String text;
  final TextStyle style;

  @override
  State<TodoText> createState() => _TodoTextState();
}

class _TodoTextState extends State<TodoText> {
  final _taps = <String, TapGestureRecognizer>{};

  @override
  void dispose() {
    for (final tap in _taps.values) {
      tap.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    int start = 0;
    for (final match in todoLinks(widget.text)) {
      final raw = match.url;
      final uri = safeUrl(raw);
      if (uri == null) continue;
      spans.add(TextSpan(text: widget.text.substring(start, match.start)));
      final tap = _taps.putIfAbsent(
        raw,
        () => TapGestureRecognizer()..onTap = () => openUrl(uri, Strings.of(context), ScaffoldMessenger.of(context)),
      );
      spans.add(
        TextSpan(
          text: raw,
          style: TextStyle(color: context.colors.link),
          recognizer: tap,
        ),
      );
      if (widget.onSaveLink case final save?) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: TextButton(onPressed: () => save(raw), child: Text(Strings.of(context).noteClipLink)),
          ),
        );
      }
      start = match.start + raw.length;
    }
    spans.add(TextSpan(text: widget.text.substring(start)));
    return Text.rich(TextSpan(children: spans), style: widget.style);
  }
}

Future<void> showTodoSheet(
  BuildContext context,
  Computers computers, {
  Computer? computer,
  TodoSummary? todo,
  PendingTodo? pending,
}) async {
  final start = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 600),
    backgroundColor: todo == null ? Colors.transparent : null,
    builder: (context) => SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(todo == null ? 8 : 16),
          child: todo == null
              ? CardBox(
                  radius: TenonRadius.xl,
                  color: context.colors['surface.popover'],
                  padding: const EdgeInsets.all(10),
                  child: ListenableBuilder(
                    listenable: computers,
                    builder: (_, _) => TodoCapture(computers, inline: false),
                  ),
                )
              : _Editor(computers, computer, todo, pending),
        ),
      ),
    ),
  );
  if (!context.mounted || computer == null) return;
  if (start case (final Computer owner, final TodoArtifact ref)) {
    openArtifact(context, owner, ref.id, ref.title);
    return;
  }
  if (start == null) return;
  final shell = AppShell.of(context);
  if (start case (final Computer host, final Session session)) {
    SessionPage.open(shell.split ? shell.context : context, host, session);
    return;
  }
  if (start is! (Computer, TodoSummary, bool)) return;
  final (owner, todoToStart, page) = start;
  if (!owner.workbenchEnabled || !page && todoToStart.status == TodoStatus.completed) return;
  if (shell.split && shell.part == ShellPart.workbench) shell.go(ShellPart.chats);
  shell.navigator.push(
    ShellRoute(
      NewTaskPage(
        computers,
        computer: owner,
        projectId: todoToStart.projectId,
        noProject: todoToStart.projectId == null,
        card: owner.resource('todo', todoToStart.id, todoToStart.title, pinned: !page),
        conversion: page ? (target: 'html', prompt: Strings.of(context).todoPagePrompt) : null,
      ),
    ),
  );
}

/// 横屏直接在左栏输入，手机和竖屏在键盘上方输入。
class TodoCapture extends StatefulWidget {
  const TodoCapture(this.computers, {this.inline = true, super.key});
  final Computers computers;
  final bool inline;

  @override
  State<TodoCapture> createState() => _TodoCaptureState();
}

class _TodoCaptureState extends State<TodoCapture> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.inline;

  final _input = TextEditingController();
  TodoTarget? _target;
  TodoQuadrant? _quadrant;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (!widget.inline) _open();
  }

  void _open() {
    _target = widget.computers.todoOutbox.initial(widget.computers.todoHosts);
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _record() async {
    if (_saving || _target == null) return;
    final (c, p) = _target!;
    final text = todoText(_input.text);
    if (text.title.isEmpty) return;
    if ((text.description?.runes.length ?? 0) > 4000) {
      setState(() => _error = Strings.of(context).todoLimit);
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.computers.todoOutbox.record(
        c,
        CreateTodo(
          todoId: newUuid(),
          title: text.title,
          description: text.description,
          projectId: p?.id,
          quadrant: _quadrant,
        ),
      );
      if (!mounted) return;
      if (!widget.inline) {
        Navigator.pop(context);
        return;
      }
      setState(() {
        _input.clear();
        _target = null;
        _quadrant = null;
        _saving = false;
        _error = null;
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = Strings.of(context).changeFailed('$error');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final s = Strings.of(context);
    final colors = context.colors;
    final target = _target;
    if (target == null) {
      return CardBox(
        child: InkWell(
          onTap: () => setState(_open),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              spacing: 10,
              children: [
                LineIcon(LineIcons.plus, color: colors.textSecondary),
                Text(s.todoHint, style: context.sizes.ui(colors.textTertiary)),
              ],
            ),
          ),
        ),
      );
    }
    final form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          autofocus: true,
          controller: _input,
          enabled: !_saving,
          minLines: widget.inline ? 1 : 2,
          maxLines: 5,
          style: context.sizes.input(context.sizes.body(colors.textBody)),
          decoration: InputDecoration.collapsed(hintText: s.todoHint, hintStyle: context.sizes.ui(colors.textTertiary)),
        ),
        if (_error != null) Text(_error!, style: context.sizes.meta(colors.error)),
        WorkbenchControls(
          computers: widget.computers,
          target: target,
          quadrant: _quadrant,
          onTarget: (v) => setState(() => _target = v),
          onQuadrant: (q) => setState(() => _quadrant = q),
          action: IconButton(
            tooltip: s.todoAdd,
            onPressed: _saving || !widget.computers.todoHosts.contains(target.$1) ? null : _record,
            icon: const LineIcon(LineIcons.arrowUp),
            style: IconButton.styleFrom(
              fixedSize: const Size.square(44),
              foregroundColor: colors.accentText,
              backgroundColor: colors.accent,
            ),
          ),
        ),
      ],
    );
    return widget.inline ? CardBox(padding: const EdgeInsets.all(12), child: form) : form;
  }
}

class WorkbenchControls extends StatefulWidget {
  const WorkbenchControls({
    required this.computers,
    required this.target,
    this.quadrant,
    this.fixedHost = false,
    this.editingOn,
    super.key,
    required this.onTarget,
    this.onQuadrant,
    this.action,
    this.due,
    this.onDue,
  });
  final Computers computers;
  final TodoTarget target;
  final TodoQuadrant? quadrant;
  final ValueChanged<TodoTarget> onTarget;
  final bool fixedHost;
  final Computer? editingOn;
  final ValueChanged<TodoQuadrant?>? onQuadrant;
  final Widget? action;
  final String? due;
  final ValueChanged<String?>? onDue;

  @override
  State<WorkbenchControls> createState() => _WorkbenchControlsState();
}

class _WorkbenchControlsState extends State<WorkbenchControls> {
  bool _pick = false;

  Future<void> _date() async {
    final day = await showDatePicker(
      context: context,
      initialDate: widget.due == null ? DateTime.now() : DateTime.parse(widget.due!),
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (day != null && mounted) widget.onDue!(DateFormat('yyyy-MM-dd', 'en').format(day));
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = context.colors;
    final (c, p) = widget.target;
    final original = widget.editingOn;
    final hosts = widget.fixedHost ? [c] : widget.computers.todoHosts;
    final projects = widget.computers.todoOutbox.projects(hosts, note: widget.onQuadrant == null);
    SheetItem projectOption(TodoTarget target) {
      final (host, project) = target;
      final issue = original == null ? null : moveIssue(original, host);
      return SheetItem(
        project!.name,
        leading: ProjectFace(project, size: 20, image: host.imageOf(project)),
        checked: p != null && projectKey(c, p) == projectKey(host, project),
        note: issue != null
            ? resourceMessage(s, issue)
            : hosts.length > 1
            ? host.host.name
            : null,
        enabled: issue == null,
        onTap: () => widget.onTarget(target),
      );
    }

    final q = widget.quadrant;
    Widget chip(String text, VoidCallback tap, {Widget? icon}) => TextButton(
      style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 6)),
      onPressed: tap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          ?icon,
          Flexible(
            child: Text(text, overflow: TextOverflow.ellipsis, style: context.sizes.meta(colors.textSecondary)),
          ),
        ],
      ),
    );
    Widget option(TodoQuadrant? value) => TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 48),
        shape: const RoundedRectangleBorder(borderRadius: TenonRadius.md),
        backgroundColor: value == q ? colors.tint : colors.selected,
        foregroundColor: value == q ? colors.link : colors.textPrimary,
      ),
      onPressed: () {
        widget.onQuadrant!(value);
        setState(() => _pick = false);
      },
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 6,
        children: [
          if (value != null) QuadrantMark(value),
          Flexible(child: Text(quadrantLabel(s, value))),
        ],
      ),
    );
    final choices = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (original == null && hosts.length > 1)
          chip(
            c.host.name,
            () => showActionSheet(context, s.computer, [
              for (final h in hosts)
                SheetItem(
                  h.host.name,
                  checked: h == c,
                  leading: PlaceIcon.computer(h, size: 20),
                  note: h.workbenchEnabled ? null : s.statusOffline,
                  onTap: () {
                    if (h == c) return;
                    final same = p == null ? null : workbenchProjects([h])[projectKey(c, p)]?.$2;
                    widget.onTarget((h, same));
                  },
                ),
            ]),
            icon: PlaceIcon.computer(c, size: 16),
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: chip(
                p?.name ?? s.project,
                () => showActionSheet(context, s.project, [
                  SheetItem(s.workbenchGlobal, checked: p == null, onTap: () => widget.onTarget((original ?? c, null))),
                  for (final target in projects.values) projectOption(target),
                ]),
                icon: p == null
                    ? LineIcon(LineIcons.folder, size: 16, color: colors.textSecondary)
                    : ProjectFace(p, size: 16, image: c.imageOf(p)),
              ),
            ),
            if (p != null)
              RoundButton(
                LineIcons.xCircle,
                plain: true,
                label: widget.action == null ? s.noProject : s.todoGlobal,
                onPressed: () => widget.onTarget((original ?? c, null)),
              ),
          ],
        ),
        if (widget.onQuadrant != null)
          chip(
            q == null ? s.todoQuadrant : quadrantLabel(s, q),
            () => setState(() => _pick = !_pick),
            icon: q == null ? LineIcon(LineIcons.table, size: 16, color: colors.textSecondary) : QuadrantMark(q),
          ),
        if (widget.onDue != null) ...[
          chip(
            widget.due ?? s.todoDue,
            _date,
            icon: LineIcon(LineIcons.calendar, size: 16, color: colors.textSecondary),
          ),
          if (widget.due != null)
            RoundButton(
              LineIcons.xCircle,
              plain: true,
              label: '${s.clear} · ${s.todoDue}',
              onPressed: () => widget.onDue!(null),
            ),
        ],
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Fold(
          open: _pick,
          builder: (_) => Column(
            spacing: 6,
            children: [
              for (int i = 0; i < 4; i += 2)
                Row(
                  spacing: 6,
                  children: [
                    Expanded(child: option(TodoQuadrant.values[i])),
                    Expanded(child: option(TodoQuadrant.values[i + 1])),
                  ],
                ),
              option(null),
            ],
          ),
        ),
        if (widget.action == null)
          choices
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: choices),
              widget.action!,
            ],
          ),
      ],
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor(this.computers, this.computer, this.todo, this.pending);
  final Computers computers;
  final Computer? computer;
  final TodoSummary todo;
  final PendingTodo? pending;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final _title = TextEditingController(text: widget.todo.title);
  late final _description = TextEditingController(text: widget.todo.description);
  late Computer? _target = widget.computer;
  late String? _project = widget.todo.projectId;
  late TodoQuadrant? _quadrant = widget.todo.quadrant;
  late String? _due = widget.todo.dueDate;
  bool _editing = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, {bool start = false, bool close = true}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      if (close) {
        Navigator.pop(context, start ? (_target!, _target!.todos[widget.todo.id], false) : null);
      } else {
        setState(() => _busy = false);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          final s = Strings.of(context);
          _error = error is ResourceIssue ? resourceMessage(s, error) : s.changeFailed('$error');
        });
      }
    }
  }

  Future<ListSessionsResult>? _archived;
  Computer? _archiveHost;

  Future<void> _convert(Computer c, TodoSummary todo, Strings s) async {
    final box = widget.computers.todoOutbox;
    final pending = box.conversion(c, todo.id);
    await showActionSheet(context, s.workbenchConvert, [
      if (todo.artifact == null)
        SheetItem(
          pending == null ? s.todoSaveNote : s.todoRetryNote,
          icon: LineIcons.article,
          enabled: !c.loadingTodos && !c.todosFailed && !box.sending.contains(pending?.id),
          onTap: () {
            if (mounted) _run(() => box.saveTodoAsNote(c, todo.id), close: false);
          },
        ),
      SheetItem(
        s.makePage,
        icon: LineIcons.fileCode,
        onTap: () {
          final current = c.todos[todo.id];
          if (mounted && current != null && c.workbenchEnabled) Navigator.pop(context, (c, current, true));
        },
      ),
    ]);
  }

  Widget _startButton(Computer c, TodoSummary todo, Strings s) {
    Widget start() => !c.workbenchEnabled
        ? const SizedBox.shrink()
        : FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: () => _save(start: true),
            child: Text(s.todoStart),
          );
    Widget back(Computer host, Session session) => FilledButton(
      style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
      onPressed: () => Navigator.pop(context, (host, session)),
      child: Text(host == c ? s.todoReturn : '${s.todoReturn} · ${host.host.name}', overflow: TextOverflow.ellipsis),
    );
    if (todo.status != TodoStatus.inProgress || todo.sessions.isEmpty) return start();
    final last = todo.sessions.reduce((a, b) => a.usedAt > b.usedAt ? a : b);
    final host = c.device(last.deviceId);
    if (host == null || !host.usable) {
      _archived = null;
      return Text(s.resourceOffline(host == null ? s.otherComputer : workbenchName(s, host)));
    }
    final session = host.find(last.sessionId, on: host)?.session;
    if (session != null) return back(host, session);
    if (host != _archiveHost) {
      _archiveHost = host;
      _archived = null;
    }
    // 不在侧栏也可能是已归档。确认删除前不能重新开始。
    return FutureBuilder(
      future: _archived ??= host.client.request<ListSessionsResult>(const ListSessions(includeArchived: true)),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return TextButton(onPressed: () => setState(() => _archived = null), child: Text(s.retry));
        }
        if (!snapshot.hasData) {
          return const SizedBox.square(dimension: 44, child: Center(child: CircularProgressIndicator()));
        }
        final archived = snapshot.data!.sessions.where((t) => t.id == last.sessionId).firstOrNull;
        return archived == null ? start() : back(host, archived);
      },
    );
  }

  void _save({bool start = false}) {
    final t = widget.todo;
    final title = _editing ? _title.text.trim() : t.title;
    final description = _editing ? (_description.text.trim().isEmpty ? null : _description.text.trim()) : t.description;
    if (title.isEmpty || title.runes.length > 200 || (description?.runes.length ?? 0) > 4000) {
      setState(() => _error = Strings.of(context).todoLimit);
      return;
    }
    // 只提交改过的字段，不覆盖另一端刚改的状态和项目。
    final update = UpdateTodo(
      todoId: t.id,
      title: title == t.title ? null : title,
      description: description == t.description ? null : Nullable(description),
      projectId: _target == widget.computer && _project == t.projectId ? null : Nullable(_project),
      quadrant: _quadrant == t.quadrant ? null : Nullable(_quadrant),
      dueDate: _due == t.dueDate ? null : Nullable(_due),
    );
    _run(() async {
      if (_target != widget.computer) {
        await moveTodo(widget.computer!, _target!, update);
      } else if (update.title != null ||
          update.description != null ||
          update.projectId != null ||
          update.quadrant != null ||
          update.dueDate != null) {
        await widget.computer!.writeTodo(update);
      }
    }, start: start);
  }

  Future<void> _delete() async {
    final s = Strings.of(context);
    final t = widget.todo;
    if (await showConfirm(
              context,
              title: s.todoDelete,
              body: s.todoDeletePrompt(t.title),
              action: s.todoDelete,
              danger: true,
            ) !=
            true ||
        !mounted) {
      return;
    }
    await _run(
      () => widget.pending != null
          ? widget.computers.todoOutbox.discard(t.id)
          : widget.computer!.writeTodo(DeleteTodo(todoId: t.id)),
    );
  }

  void _move() {
    final s = Strings.of(context);
    final cmd = widget.pending!.command;
    showActionSheet(context, s.todoMove, [
      for (final c in widget.computers.todoHosts)
        SheetItem(
          c.host.name,
          note: s.workbenchGlobal,
          onTap: () => _run(
            () => widget.computers.todoOutbox.record(
              c,
              CreateTodo(
                todoId: cmd.todoId,
                title: cmd.title,
                description: cmd.description,
                quadrant: cmd.quadrant,
                dueDate: cmd.dueDate,
              ),
            ),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.computers,
    builder: (context, _) {
      final s = Strings.of(context);
      final colors = context.colors;
      final t = widget.todo;
      final c = widget.computer;
      final box = widget.computers.todoOutbox;
      final pending = widget.pending;
      final local = pending != null && box.items.contains(pending) && !box.sending.contains(t.id);
      final edit = pending == null && c != null && c.workbenchEnabled && c.todos.containsKey(t.id);
      final p = _target == null ? null : projectOf(_target!, _project);
      final current = c?.todos[t.id] ?? t;
      final owner = c?.device(current.artifact?.deviceId);
      final conversion = c == null ? null : box.conversion(c, t.id);
      final modified =
          _editing || _target != c || _project != t.projectId || _quadrant != t.quadrant || _due != t.dueDate;
      Widget field(TextEditingController controller, String hint, TextStyle style) => TextField(
        controller: controller,
        style: context.sizes.input(style),
        maxLines: null,
        decoration: colors.inputDecoration(hint: hint, fill: colors.popoverInput),
      );
      final saveLink = modified || !edit || current.artifact != null || conversion != null
          ? null
          : (String url) async {
              final saved = await showNoteSheet(context, widget.computers, source: (c, t), link: url);
              if (saved && context.mounted) Navigator.pop(context);
            };
      final title = context.sizes.title(colors.textPrimary);
      final body = context.sizes.body(colors.textBody);
      return AbsorbPointer(
        absorbing: _busy,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Row(
              children: [
                Expanded(
                  child: edit && _editing
                      ? field(_title, s.todoTitle, title)
                      : TodoText(_title.text, style: title, onSaveLink: saveLink),
                ),
                if (edit && !_editing)
                  RoundButton(
                    LineIcons.pencilSimple,
                    plain: true,
                    label: s.todoEdit,
                    onPressed: () => setState(() => _editing = true),
                  ),
                if (edit || local) RoundButton(LineIcons.trash, plain: true, label: s.todoDelete, onPressed: _delete),
              ],
            ),
            if (_editing && edit)
              field(_description, s.todoDescription, body)
            else if (_description.text.isNotEmpty)
              TodoText(_description.text, style: body, onSaveLink: saveLink),
            if (current.artifact case final ref?)
              TextButton.icon(
                onPressed: owner == null ? null : () => Navigator.pop(context, (owner, ref)),
                icon: LineIcon(artifactIcon(owner?.artifacts[ref.id]?.kind)),
                label: Text(
                  [
                    owner?.artifacts[ref.id]?.title ?? ref.title,
                    if (owner != c) owner?.host.name ?? s.otherComputer,
                  ].join(' · '),
                ),
              ),
            if (edit)
              WorkbenchControls(
                computers: widget.computers,
                editingOn: c,
                target: (_target!, p),
                quadrant: _quadrant,
                due: _due,
                onTarget: (v) => setState(() {
                  _target = v.$1;
                  _project = v.$2?.id;
                }),
                onQuadrant: (q) => setState(() => _quadrant = q),
                onDue: (day) => setState(() => _due = day),
              )
            else
              Text(
                [
                  if (pending != null) s.todoQueued,
                  if (c == null && pending != null) s.todoRemoved(pending.name),
                  if (c != null && !c.workbenchEnabled) s.workbenchReadOnly(workbenchName(s, c)),
                  ?p?.name,
                  quadrantLabel(s, _quadrant),
                  ?_due,
                  ?box.errors[t.id],
                ].join(' · '),
                style: context.sizes.ui(colors.textSecondary),
              ),
            if (_error != null) Text(_error!, style: context.sizes.meta(colors.error)),
            if (box.errors[conversion?.id] case final String error)
              Text(
                conversion?.fromTodo == true ? s.todoNoteFailed : s.changeFailed(error),
                style: context.sizes.meta(colors.error),
              ),
            // 送不出去的也能改存，例如原来的项目已经移除。
            if (local && (c == null || box.errors.containsKey(t.id)) && widget.computers.todoHosts.isNotEmpty)
              FilledButton(onPressed: _move, child: Text(s.todoMove)),
            if (local && c != null && c.workbenchEnabled)
              FilledButton(
                onPressed: () {
                  box.send(c);
                  Navigator.pop(context);
                },
                child: Text(s.retry),
              ),
            if (!edit && c != null && t.status == TodoStatus.inProgress && t.sessions.isNotEmpty) _startButton(c, t, s),
            if (edit)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 12,
                children: [
                  if (modified)
                    TextButton(onPressed: _save, child: Text(s.save))
                  else
                    TextButton.icon(
                      onPressed: () => _convert(c, current, s),
                      icon: const LineIcon(LineIcons.arrowsLeftRight),
                      label: Text(s.workbenchConvert),
                    ),
                  if (current.status != TodoStatus.completed && !_editing) Flexible(child: _startButton(c, current, s)),
                ],
              ),
          ],
        ),
      );
    },
  );
}
