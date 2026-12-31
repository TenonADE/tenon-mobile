import 'package:tenon_protocol/tenon_protocol.dart';

import 'computer.dart';

/// 卡片只持有生成时的摘要。只撤销仍与卡片一致的那次写入。
class WorkbenchUndo {
  WorkbenchUndo(this.chat, this.sessionId, this.item, {this.turnEnd});
  final Computer chat;
  Computer? get owner => chat.device(item is TodoCompletedItem ? (item as TodoCompletedItem).todo.deviceId : null);
  final String sessionId;
  final SessionItem item;
  final int? turnEnd;

  bool undone(String id) => chat.undone.contains((sessionId, item.id, id));
  bool get ready {
    final computer = owner;
    return computer != null && computer.workbenchEnabled && !computer.loadingTodos && !computer.todosFailed;
  }

  bool _matches(TodoCard card, TodoSummary todo) =>
      card.title == todo.title &&
      card.quadrant == todo.quadrant &&
      card.project?.projectId == todo.projectId &&
      (card.project == null || card.project!.deviceId == owner?.host.deviceId);

  Map<String, Command> get commands {
    if (!ready) return {};
    final computer = owner!;
    final end = item.endedAt ?? turnEnd;
    bool current(int at) => end == null || at <= end;
    switch (item) {
      case TodosCreatedItem(:final todos):
        return {
          for (final card in todos)
            if (computer.todos[card.todoId] case final t?
                when !undone(t.id) &&
                    _matches(card, t) &&
                    t.status == TodoStatus.pending &&
                    t.updatedAt == t.createdAt &&
                    current(t.createdAt))
              t.id: DeleteTodo(todoId: t.id),
        };
      case TodoCompletedItem(:final todo, :final previousStatus):
        final t = computer.todos[todo.todoId];
        if (t == null ||
            undone(t.id) ||
            !_matches(todo, t) ||
            t.status != TodoStatus.completed ||
            t.completedAt != t.updatedAt ||
            !current(t.updatedAt)) {
          return {};
        }
        return {t.id: UpdateTodo(todoId: t.id, status: previousStatus)};
      default:
        return {};
    }
  }

  Future<void> run() async {
    final batch = commands;
    if (batch.isEmpty) return;
    final computer = owner!;
    final versions = {for (final id in batch.keys) id: computer.todos[id]!.updatedAt};
    // 点击时先核对电脑上的最新列表。逐条删除期间也可能收到其他设备的修改。
    await computer.refreshTodos();
    for (final id in batch.keys) {
      final command = commands[id];
      if (command == null) continue;
      if (computer.todos[id]?.updatedAt != versions[id]) continue;
      await computer.writeTodo(command);
      chat.undone.add((sessionId, item.id, id));
    }
  }
}
