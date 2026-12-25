import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/timeline.dart';
import 'connection_notice.dart';
import 'item_rows.dart';
import 'reply_card.dart';
import 'session_page.dart';
import 'theme.dart';

/// 在底部弹层里处理一个会话里等用户的事，返回用户是否要进入会话。
///
/// 用弹层而不是在列表里就地展开：列表会随各台电脑的动静增减和换位，展开的卡片跟着移动容易点错。
Future<bool> showNeedsYouSheet(
  BuildContext context,
  Computer computer,
  Session session,
  Conversation conversation, {
  required String title,
}) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      // 顶上留一截，点那里可以收起。
      constraints: BoxConstraints(maxWidth: 640, maxHeight: MediaQuery.sizeOf(context).height * 0.9),
      builder: (_) => _Sheet(computer, session, conversation, title: title),
    ) ??
    false;

class _Sheet extends StatefulWidget {
  const _Sheet(this.computer, this.session, this.conversation, {required this.title});

  final Computer computer;
  final Session session;
  final Conversation conversation;
  final String title;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  /// 打开后等过用户处理的条目。处理完的留在原处显示结果。
  final _shown = <String>{};

  /// 都处理完后，留一会儿让用户看到结果再收起。
  Timer? _closing;

  @override
  void initState() {
    super.initState();
    _sync();
    widget.conversation.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.conversation.removeListener(_onChange);
    _closing?.cancel();
    super.dispose();
  }

  void _onChange() => setState(_sync);

  void _sync() {
    final waiting = widget.conversation.timeline?.waitingIds.toList();
    if (waiting == null) return;
    // 连点列表里的一行时，第二下会落到刚出现的卡片上。
    if (_shown.isEmpty) widget.conversation.markShifted();
    _shown.addAll(waiting);
    if (waiting.isEmpty) {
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
        listenable: widget.computer,
        builder: (context, _) {
          final exists = widget.computer.sessions!.any((item) => item.id == widget.session.id);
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

  Widget _header(BuildContext context, bool exists) {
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
                  widget.computer.host.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.sizes.meta(colors.textTertiary),
                ),
              ],
            ),
          ),
          if (exists)
            TextButton(onPressed: () => Navigator.pop(context, true), child: Text(Strings.of(context).openTask)),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final _Sheet(:computer, :session, :conversation) = widget;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (computer.status != ConnectionStatus.open) ConnectionNotice(computer),
        SessionScope(
          computer,
          session,
          conversation,
          child: switch (conversation.timeline) {
            null => const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: CircularProgressIndicator()),
            ),
            final timeline => _cards(context, timeline),
          },
        ),
      ],
    );
  }

  Widget _cards(BuildContext context, Timeline timeline) {
    final strings = Strings.of(context);
    final Conversation(:draft, :batchLocked, :interrupted, :failure) = widget.conversation;
    final unsent = draft.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final id in _shown)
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
        // 提问卡随消息发出，会话页里这些显示在输入框旁边。
        if (timeline.openBatch != null) ...[
          if (unsent.isNotEmpty && !batchLocked)
            Text(strings.draftGoesAlong(unsent), style: context.sizes.meta(context.colors.textSecondary)),
          if (interrupted || failure != null) SendNotice(widget.conversation),
        ],
        if (_closing != null) _Hint(strings.nothingLeft),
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
