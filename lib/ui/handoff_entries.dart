import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/usage.dart';
import 'brief.dart';
import 'card.dart';
import 'fold.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'request_rows.dart';
import 'session_links.dart';
import 'session_page.dart';
import 'theme.dart';
import 'timeline_view.dart';
import 'tokens.gen.dart';
import 'wall.dart';

/// 交接、上下文整理和发送前预览共用。正文是原文，不能当成当前对话的 Markdown 链接。
class ContextSections extends StatelessWidget {
  const ContextSections(this.computer, this.sections, {super.key});
  final Computer? computer;
  final List<ContextSection> sections;

  static bool visible(ContextSection section) => section.text.isNotEmpty || section.error != null;

  String _label(Strings s, ContextSection section) {
    final title = switch (section.kind) {
      ContextSectionKind.plugin =>
        computer?.pluginName(section.pluginId ?? '', s.localeName) ?? section.pluginId ?? s.plugin,
      ContextSectionKind.recentMessages => s.carriedRecentMessages,
      ContextSectionKind.userMessages => s.carriedUserMessages,
      ContextSectionKind.compaction => s.carriedCompaction,
      ContextSectionKind.tools => s.carriedTools,
    };
    return [
      title,
      if (section.error != null)
        s.carriedMissing
      else ...[
        s.carriedCount(section.count),
        s.carriedTokens(compactTokens(section.estimatedTokens)),
        if (section.omitted > 0) s.carriedOmitted(section.omitted),
      ],
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final style = context.sizes.meta(context.colors.textSecondary);
    return BriefBox(
      children: [
        if (!sections.any(visible)) Text(s.handoffEmpty, style: style),
        for (final section in sections.where(visible)) ...[
          Row(
            children: [
              Expanded(child: Text(_label(s, section), style: style)),
              if (section.text.isNotEmpty)
                IconButton(
                  tooltip: MaterialLocalizations.of(context).copyButtonLabel,
                  onPressed: () => copyText(context, section.text),
                  icon: LineIcon(LineIcons.copy, size: context.sizes.icon),
                ),
            ],
          ),
          if (section.text.isNotEmpty) SelectableText(section.text, style: context.sizes.ui(context.colors.textBody)),
        ],
      ],
    );
  }
}

class ContextCard extends StatelessWidget {
  const ContextCard(this.item, {super.key});
  final SessionItem item;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final view = context.findAncestorStateOfType<TimelineViewState>()!;
    final open = view.isOpen(item.id);
    final (sections, tokens) = switch (item) {
      HandoffItem(:final sections, :final estimatedTokens) ||
      ContextRefreshItem(:final sections, :final estimatedTokens) => (sections, estimatedTokens),
      _ => throw StateError('Expected a context item'),
    };
    final refresh = item is ContextRefreshItem ? item as ContextRefreshItem : null;
    final failed = refresh?.status == ContextRefreshItemStatus.failed;
    final title = failed ? s.contextRefreshFailed : s.contextRefreshDone;
    Widget card(String label, VoidCallback? jump) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: BriefHead(
                refresh == null ? LineIcons.arrowsLeftRight : LineIcons.stack,
                label,
                notes: [
                  if (refresh == null) TextSpan(text: s.handoffCarried),
                  if (failed)
                    TextSpan(
                      text: refresh?.reason,
                      style: TextStyle(color: context.colors.error),
                    )
                  else
                    TextSpan(text: s.carriedTokens(compactTokens(tokens))),
                ],
                onTap: jump,
              ),
            ),
            if (sections.any(ContextSections.visible))
              IconButton(
                tooltip: open ? s.showLess : s.handoffShow,
                onPressed: () => view.toggle(context, item.id),
                icon: FoldCaret(open, flip: true, size: context.sizes.icon),
              ),
          ],
        ),
        Fold(
          open: open,
          builder: (context) => Padding(
            padding: const EdgeInsets.only(top: SpaceTokens.space8),
            child: ContextSections(SessionScope.maybeOf(context)?.computer, sections),
          ),
        ),
      ],
    );
    if (item case HandoffItem(:final fromSessionId)) {
      return CardBox(
        padding: const EdgeInsets.all(SpaceTokens.space12),
        child: _OtherChat(fromSessionId, (name, jump) => card(name == null ? s.handoff : s.handoffFrom(name), jump)),
      );
    }
    return card(title, null);
  }
}

class HandoffLink extends StatelessWidget {
  const HandoffLink(this.id, {super.key, this.task = false});
  final String id;
  final bool task;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final link = _OtherChat(
      id,
      (name, jump) => InkWell(
        onTap: jump,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: SpaceTokens.space4,
          children: [
            LineIcon(LineIcons.arrowsLeftRight, size: context.sizes.icon),
            Flexible(
              child: Text(
                name == null
                    ? s.handoffTo
                    : task
                    ? s.delegationTakenOver(name)
                    : s.handoffToNamed(name),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.sizes.meta(context.colors.textSecondary),
              ),
            ),
            if (jump != null) LineIcon(LineIcons.caretRight, size: context.sizes.icon),
          ],
        ),
      ),
    );
    return task ? link : Center(child: WallNote(child: link));
  }
}

/// 另一头必在项目电脑上。归档后从快照取标题和打开对话需要的 Session。
class _OtherChat extends StatefulWidget {
  const _OtherChat(this.id, this.builder);
  final String id;
  final Widget Function(String?, VoidCallback?) builder;

  @override
  State<_OtherChat> createState() => _OtherChatState();
}

class _OtherChatState extends State<_OtherChat> {
  late final computer = SessionScope.of(context).computer;
  Session? _archived;
  bool _online = false;

  Session? get _session => computer.find(widget.id, on: computer)?.session ?? _archived;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final online = RequestScope.of(context).online;
    if (online && !_online && _session == null) _read();
    _online = online;
  }

  Future<void> _read() async {
    try {
      final page = await computer.client.request<Snapshot>(GetSnapshot(sessionId: widget.id, limit: 1));
      if (mounted) {
        setState(() => _archived = page.entities.whereType<Session>().where((s) => s.id == widget.id).firstOrNull);
      }
    } on Exception catch (error) {
      debugPrint('读取交接对话失败: $error');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: computer,
    builder: (context, _) {
      final session = _session;
      return session == null
          ? widget.builder(null, null)
          : widget.builder(
              mentionTitle(Strings.of(context), session),
              () => SessionPage.open(context, computer, session),
            );
    },
  );
}
