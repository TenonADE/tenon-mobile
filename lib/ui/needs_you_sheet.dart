import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/conversation.dart';
import '../state/tasks.dart';
import '../state/timeline.dart';
import 'connection_notice.dart';
import 'item_rows.dart';
import 'reply_card.dart';
import 'session_page.dart';
import 'task_menus.dart';
import 'theme.dart';

/// 按所属对话展示。每个请求保留自己的订阅和 SessionScope，即使父对话还没收到子 Agent 卡片也能处理。
Future<Task?> showNeedsYouSheet(BuildContext context, Task task, List<Task> sources, {required String title}) async {
  // 待处理条目不论多早都会给出，其他内容只取一条。
  final chats = {for (final source in sources) source: source.computer.conversation(source.session.id)..open(limit: 1)};
  try {
    return await showModalBottomSheet<Task>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxWidth: 640, maxHeight: MediaQuery.sizeOf(context).height * 0.9),
      builder: (_) => _Sheet(task, chats, title: title),
    );
  } finally {
    for (final chat in chats.values) {
      chat.close();
    }
  }
}

class _Sheet extends StatefulWidget {
  const _Sheet(this.task, this.chats, {required this.title});

  final Task task;
  final Map<Task, Conversation> chats;
  final String title;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  /// 打开后等过用户处理的条目。处理完的留在原处显示结果。
  final _shown = <Task, Set<String>>{};
  late final _changes = Listenable.merge(widget.chats.values.toList());

  /// 都处理完后，留一会儿让用户看到结果再收起。
  Timer? _closing;

  @override
  void initState() {
    super.initState();
    _sync();
    _changes.addListener(_onChange);
  }

  @override
  void dispose() {
    _changes.removeListener(_onChange);
    _closing?.cancel();
    super.dispose();
  }

  void _onChange() => setState(_sync);

  void _sync() {
    var done = true;
    for (final MapEntry(key: task, value: chat) in widget.chats.entries) {
      final waiting = chat.timeline?.waitingIds;
      if (waiting == null || waiting.isNotEmpty) done = false;
      if (waiting == null) continue;
      (_shown[task] ??= {}).addAll(waiting);
    }
    if (done) {
      _closing ??= Timer(const Duration(milliseconds: 1500), _close);
    } else {
      _closing?.cancel();
      _closing = null;
    }
  }

  void _close() {
    // 用户可能已经自己收起，正在退场。
    if (ModalRoute.of(context)!.isCurrent) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: widget.task.computer,
        builder: (context, _) {
          final exists = _exists(widget.task);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _header(context, exists),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: exists ? _content(context) : _Hint(Strings.of(context).taskGone),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );

  bool _exists(Task task) => task.computer.sessions?.any((item) => item.id == task.session.id) ?? false;

  Widget _header(BuildContext context, bool exists) {
    final target = widget.chats.length == 1 ? widget.chats.keys.single : widget.task;
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.sizes.title(colors.textPrimary),
                ),
                Text(
                  widget.task.computer.host.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.sizes.meta(colors.textTertiary),
                ),
              ],
            ),
          ),
          if (exists && _exists(target))
            TextButton(onPressed: () => Navigator.pop(context, target), child: Text(Strings.of(context).openTask)),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final computer = widget.task.computer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (computer.status != ConnectionStatus.open) ConnectionNotice(computer, page: 'needs_you'),
        for (final MapEntry(key: task, value: chat) in widget.chats.entries)
          if (_exists(task)) ...[
            if (task.isSubagent)
              Text(titleOf(Strings.of(context), task), style: context.sizes.meta(context.colors.textSecondary)),
            SessionScope(
              computer,
              task.session,
              chat,
              key: ValueKey(task.session.id),
              child: switch (chat.timeline) {
                null => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                ),
                final timeline => _cards(context, task, chat, timeline),
              },
            ),
          ] else
            _Hint(Strings.of(context).taskGone),
        if (_closing != null) _Hint(Strings.of(context).nothingLeft),
      ],
    );
  }

  Widget _cards(BuildContext context, Task task, Conversation chat, Timeline timeline) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      for (final id in _shown[task] ?? const <String>{})
        if (timeline.entry(id) case final entry?)
          _Slot(
            key: ValueKey(id),
            waiting: isWaiting(entry.value),
            child: isWaiting(entry.value)
                ? ItemRow(TimelineRow(id, [entry]), timeline)
                : ReplyCard(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: ItemRow(TimelineRow(id, [entry]), timeline),
                  ),
          ),
      if (timeline.openBatch != null) BatchNotes(task, chat),
    ],
  );
}

/// 提问卡随消息发出：写明会带上还没发的话，以及没发成的原因。会话页里这些显示在输入框旁边。
class BatchNotes extends StatelessWidget {
  const BatchNotes(this.task, this.chat, {super.key});

  final Task task;
  final Conversation chat;

  @override
  Widget build(BuildContext context) {
    final Conversation(:draft, :batchLocked, :interrupted, :failure) = chat;
    final unsent = [
      if (draft.text.trim() case final text when text.isNotEmpty) text,
      for (final file in chat.uploads.files) file.name,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (unsent.isNotEmpty && !batchLocked)
          Text(Strings.of(context).draftGoesAlong(unsent), style: context.sizes.meta(context.colors.textSecondary)),
        if (interrupted || failure != null)
          SendNotice(chat, computer: task.computer, harness: task.harness, page: 'needs_you'),
      ],
    );
  }
}

/// 处理完后仍占原来的高度，别的卡片不会移到手指下面。
class _Slot extends StatefulWidget {
  const _Slot({super.key, required this.waiting, required this.child});

  final bool waiting;
  final Widget child;

  @override
  State<_Slot> createState() => _SlotState();
}

class _SlotState extends State<_Slot> {
  double _height = 0;

  @override
  void didUpdateWidget(_Slot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.waiting && !widget.waiting) _height = (context.findRenderObject()! as RenderBox).size.height;
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: widget.waiting ? 0 : _height),
    child: Align(alignment: Alignment.centerLeft, heightFactor: 1, child: widget.child),
  );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(text, textAlign: TextAlign.center, style: context.sizes.meta(context.colors.textTertiary)),
    ),
  );
}
