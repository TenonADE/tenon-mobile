import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/timeline.dart';
import 'card.dart';
import 'line_icon.dart';
import 'session_page.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// Domo 由电脑判断是否该整理。话题按当前用量提醒，续开时仍归原主对话。
class ContextHint extends StatefulWidget {
  const ContextHint(this.computer, this.session, this.chat, {super.key});

  final Computer computer;
  final Session session;
  final Conversation chat;

  @override
  State<ContextHint> createState() => _ContextHintState();
}

class _ContextHintState extends State<ContextHint> {
  Object? _loaded;
  bool _suggest = false;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ContextHint oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
  }

  // 输入栏随会话和电脑更新。重连、快照、用量、轮次变化时重读，忽略旧查询的结果。
  void _load() {
    final ContextHint(:computer, :session, :chat) = widget;
    final supported =
        session.topicOf == null &&
        computer.client.supports((f) => f.contextRefresh) &&
        (session.plugins?.any((binding) {
              final plugin = computer.plugin(binding.pluginId);
              return plugin != null && plugin.enabled && plugin.manifest.contributes.coordinator == true;
            }) ??
            false);
    if (!supported) _suggest = false;
    final timeline = chat.timeline;
    final now = supported && chat.live ? (timeline, timeline?.usage, timeline?.activeTurnId) : null;
    if (now == _loaded) return;
    _loaded = now;
    if (now != null) _read(now);
  }

  Future<void> _read(Object key) async {
    try {
      final status = await widget.computer.client.request<ContextStatus>(
        GetContextStatus(sessionId: widget.session.id),
      );
      if (mounted && key == _loaded) setState(() => _suggest = status.suggestRefresh);
    } on Exception catch (error) {
      debugPrint('读取上下文状态失败: $error');
    }
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await widget.computer.client.request<Ok>(RefreshContext(sessionId: widget.session.id));
      if (mounted) {
        _suggest = false;
        _loaded = null;
        _load();
      }
    } on Exception catch (error) {
      if (!mounted) return;
      final s = Strings.of(context);
      final reason = switch (error) {
        RequestFailed(error: CommandError(code: 'SessionBusy')) => s.contextBusy,
        RequestFailed(error: CommandError(:final message)) => message,
        Disconnected() => s.contextOffline,
        _ => '$error',
      };
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${s.contextFailed} · $reason')));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ContextHint(:computer, :session, :chat) = widget;
    if (session.topicOf != null) {
      if ((chat.timeline?.context?.ratio ?? 0) < 0.8 || computer.quietTopics.contains(session.id)) {
        return const SizedBox.shrink();
      }
      return _hint(context);
    }
    if (!_suggest) return const SizedBox.shrink();
    final children = chat.timeline?.subagents.toList() ?? const <Entry>[];
    return ListenableBuilder(
      listenable: Listenable.merge(children),
      builder: (context, _) => _hint(
        context,
        subagentBusy: children.any(
          (entry) => switch (entry.value) {
            SubagentItem(status: ItemStatus.running || ItemStatus.pending) => true,
            _ => false,
          },
        ),
      ),
    );
  }

  Widget _hint(BuildContext context, {bool subagentBusy = false}) {
    final ContextHint(:computer, :session, :chat) = widget;
    final timeline = chat.timeline;
    final main = session.topicOf;
    final topic = main != null;
    final s = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    final online = computer.usable && (topic || chat.live);
    final blocked = switch (topic) {
      true when !computer.usable && !computer.buffering => s.submitOffline,
      true when !computer.client.supports((f) => f.topics) => s.topicUpgrade,
      true when computer.branching(session.id) => s.topicStarting,
      true when chat.running || chat.sending || timeline?.pendingRequests == true => s.topicBusy,
      false when _refreshing => null,
      false when !computer.buffering && (!chat.showLive || !computer.usable) => s.contextOffline,
      false when chat.running || chat.sending => s.contextReplying,
      false when timeline?.pendingRequests == true => s.contextWaiting,
      false when subagentBusy => s.contextSubagent,
      _ => null,
    };
    Widget action(String label, VoidCallback onTap) => TextButton(
      style: TextButton.styleFrom(
        textStyle: sizes.meta(colors.link, weight: FontWeight.w600),
        minimumSize: Size(0, sizes.row),
        padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: online && blocked == null && !_refreshing ? onTap : null,
      child: Text(label),
    );
    void open(bool archive) => SessionPage.branch(
      context,
      OpenTopic(sessionId: main!, continueFrom: session.id, archivePrevious: archive ? true : null),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: SpaceTokens.space8),
      child: CardBox(
        padding: const EdgeInsets.only(left: SpaceTokens.space12, right: SpaceTokens.space4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      LineIcon(LineIcons.warning, size: sizes.icon, color: colors.waiting),
                      const SizedBox(width: SpaceTokens.space4),
                      Expanded(child: Text(topic ? s.topicFull : s.contextFull, style: sizes.meta(colors.waiting))),
                      if (topic)
                        IconButton(
                          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                          icon: LineIcon(LineIcons.x, size: sizes.icon),
                          onPressed: () => setState(() => computer.quietTopics.add(session.id)),
                        ),
                    ],
                  ),
                  if (blocked != null) Text(blocked, style: sizes.meta(colors.textSecondary)),
                  if (topic)
                    Wrap(
                      children: [action(s.topicNext, () => open(false)), action(s.topicNextArchive, () => open(true))],
                    ),
                ],
              ),
            ),
            if (!topic)
              Flexible(
                fit: FlexFit.loose,
                child: action(_refreshing ? s.contextRefreshing : s.contextRefresh, _refresh),
              ),
          ],
        ),
      ),
    );
  }
}
