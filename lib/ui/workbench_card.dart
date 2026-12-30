import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/workbench_undo.dart';
import 'app_shell.dart';
import 'card.dart';
import 'line_icon.dart';
import 'session_links.dart';
import 'session_page.dart';
import 'theme.dart';
import 'todo_sheet.dart';
import 'workbench_page.dart';

class WorkbenchCard extends StatefulWidget {
  const WorkbenchCard(this.item, {super.key, this.turnEnd});
  final SessionItem item;
  final int? turnEnd;

  @override
  State<WorkbenchCard> createState() => _WorkbenchCardState();
}

class _WorkbenchCardState extends State<WorkbenchCard> {
  bool _busy = false;
  String? _error;

  Future<void> _undo(WorkbenchUndo undo) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await undo.run();
    } on Exception catch (error) {
      if (mounted) _error = Strings.of(context).changeFailed('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = SessionScope.maybeOf(context);
    final chat = scope?.computer;
    final s = Strings.of(context);
    final colors = context.colors;
    final item = widget.item;
    final todos = switch (item) {
      TodosCreatedItem(:final todos) => todos,
      TodoCompletedItem(:final todo) => [todo],
      _ => const <TodoCard>[],
    };
    final title = switch (item) {
      NoteSavedItem() => s.noteSaved,
      TodoCompletedItem() => s.todoCompleted,
      _ => s.todoCreated,
    };
    final undo = chat == null ? null : WorkbenchUndo(chat, scope!.session.id, item, turnEnd: widget.turnEnd);
    return ListenableBuilder(
      listenable: Listenable.merge(chat?.all().toList() ?? []),
      builder: (context, _) {
        final c = undo?.owner;
        final ready = undo?.ready == true;
        final commands = undo?.commands ?? {};
        final rows = <Widget>[];
        var available = false;
        Widget line(String name, List<String> detail, {TodoQuadrant? quadrant, VoidCallback? open}) => InkWell(
          onTap: open,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              spacing: 8,
              children: [
                LineIcon(
                  item is NoteSavedItem
                      ? LineIcons.article
                      : item is TodoCompletedItem
                      ? LineIcons.checkCircle
                      : LineIcons.listChecks,
                  color: colors.textSecondary,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: context.sizes.ui(colors.textPrimary)),
                      Row(
                        spacing: 8,
                        children: [
                          if (quadrant != null) QuadrantMark(quadrant),
                          Expanded(child: Text(detail.join(' · '), style: context.sizes.meta(colors.textSecondary))),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );

        for (final card in todos) {
          final id = card.todoId;
          final todo = ready ? c!.todos[id] : null;
          final changed = ready && !commands.containsKey(id);
          if (todo != null) available = true;
          rows.add(
            line(
              todo?.title ?? card.title,
              [
                if (c != chat) c?.host.name ?? s.otherComputer,
                if (todo == null)
                  card.project?.name ?? s.workbenchGlobal
                else
                  c!.projects.where((p) => p.id == todo.projectId).firstOrNull?.name ??
                      (todo.projectId == null ? s.workbenchGlobal : card.project?.name ?? s.project),
                quadrantLabel(s, todo == null ? card.quadrant : todo.quadrant),
                if (changed)
                  if (undo!.undone(id) &&
                      (todo == null || item is TodoCompletedItem && todo.status == item.previousStatus))
                    s.workbenchUndone
                  else if (todo == null)
                    s.workbenchDeleted
                  else
                    switch (todo.status) {
                      TodoStatus.completed => item is TodoCompletedItem ? s.workbenchChanged : s.todoCompleted,
                      TodoStatus.inProgress => s.todoDoing,
                      TodoStatus.pending => item is TodoCompletedItem ? s.todoPending : s.workbenchChanged,
                    },
              ],
              quadrant: todo == null ? card.quadrant : todo.quadrant,
              open: todo == null
                  ? null
                  : () => showTodoSheet(context, AppShell.of(context).widget.computers, computer: c, todo: todo),
            ),
          );
        }
        if (item case NoteSavedItem(:final noteId, :final title, :final projects)) {
          final note = ready ? c!.notes[noteId] : null;
          final linked = note?.projects ?? projects;
          if (note != null) available = true;
          rows.add(
            line(note?.title ?? title, [
              if (note != null) ...[noteSource(s, note), s.noteImages(note.imageCount)],
              if (linked.isEmpty) s.workbenchGlobal else ...linked.map((p) => p.name),
              if (ready && !commands.containsKey(noteId))
                undo!.undone(noteId) && note == null
                    ? s.workbenchUndone
                    : note == null
                    ? s.workbenchDeleted
                    : s.workbenchChanged,
            ]),
          );
        }
        void view() {
          final computers = AppShell.of(context).widget.computers;
          if (item is NoteSavedItem) {
            openNote(context, computers, c, item.noteId);
          } else {
            AppShell.open(context, WorkbenchPage(computers));
          }
        }

        return CardBox(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(title, style: context.sizes.title(colors.textPrimary)),
              Container(
                decoration: BoxDecoration(color: colors.field, borderRadius: TenonRadius.md),
                child: Column(children: rows),
              ),
              if (_error != null) Text(_error!, style: context.sizes.meta(colors.error)),
              if (c != null && c.todosEnabled && (item is NoteSavedItem ? c.notesFailed : c.todosFailed))
                TextButton(onPressed: item is NoteSavedItem ? c.refreshNotes : c.refreshTodos, child: Text(s.retry)),
              if (available && item is! TodoCompletedItem || commands.isNotEmpty)
                Wrap(
                  spacing: 8,
                  children: [
                    if (available && item is! TodoCompletedItem)
                      TextButton(onPressed: view, child: Text(s.viewWorkbench)),
                    if (commands.isNotEmpty)
                      TextButton(onPressed: _busy ? null : () => _undo(undo!), child: Text(s.undo)),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
