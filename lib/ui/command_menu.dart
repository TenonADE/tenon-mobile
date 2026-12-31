import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/new_task.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 光标在开头的命令名里，路径不算。选中时替换整个命令名，保留参数。
({String query, int end})? commandAt(TextEditingValue value) {
  final selection = value.selection;
  if (!selection.isCollapsed || selection.end <= 0) return null;
  final end = RegExp(r'^/[^\s/]*(?=\s|$)').firstMatch(value.text)?.end;
  if (end == null || selection.end > end) return null;
  return (query: value.text.substring(1, selection.end).toLowerCase(), end: end);
}

String? _description(InputCommand command, Strings s) {
  if (command.source != InputCommandSource.runtime) return command.description;
  return switch (command.name) {
    'compact' => s.commandBuiltinCompact,
    'review' => command.description ?? s.commandBuiltinReview,
    'context' => s.commandBuiltinContext,
    'usage' => s.commandBuiltinUsage,
    'init' => s.commandBuiltinInit,
    'code-review' => s.commandBuiltinCodeReview,
    'security-review' => s.commandBuiltinSecurityReview,
    'simplify' => s.commandBuiltinSimplify,
    _ => command.description,
  };
}

typedef _Option = ({InputCommand command, String? description, int rank});

/// 组的顺序固定，组内前缀优先。只有名字全不符且读完了，才查说明。
List<_Option> _filter(Iterable<InputCommand> commands, String query, Strings s, bool loading) {
  final groups = <(InputCommandSource, int), List<_Option>>{};
  var byName = false;
  for (final command in commands) {
    final name = command.name.toLowerCase();
    final description = _description(command, s);
    final rank = name.startsWith(query) || name.contains(':$query')
        ? 0
        : name.contains(query)
        ? 1
        : 2;
    if (rank == 2 && (loading || !(description?.toLowerCase().contains(query) ?? false))) continue;
    if (rank < 2) byName = true;
    (groups[(command.source, rank)] ??= []).add((command: command, description: description, rank: rank));
  }
  return [
    for (final source in InputCommandSource.values)
      for (final rank in byName ? [0, 1] : [2]) ...?groups[(source, rank)],
  ];
}

class CommandMenu extends StatefulWidget {
  const CommandMenu(this.computer, this.chat, this.query, this.pick, this.menu, {super.key, this.task});
  final Computer computer;
  final Conversation? chat;

  /// 还没建好的对话，这时没有 [chat]。
  final NewTask? task;
  final String query;
  final ValueChanged<InputCommand> pick;
  final GlobalKey<LookupListState> menu;

  @override
  State<CommandMenu> createState() => CommandMenuState();
}

class CommandMenuState extends State<CommandMenu> {
  Object? _target;
  List<InputCommand> _commands = [];
  bool _loading = false;
  bool _incomplete = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CommandMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
  }

  void _load() {
    final computer = widget.computer;
    final chat = widget.chat;
    final session = chat?.session;
    final task = widget.task;
    final next = chat?.handoff;
    final picking = next?.runtime != null;
    final agent = picking ? next!.runtime!.id : session?.runtimeId ?? task?.runtime?.id;
    final peer = picking ? next!.remote : session?.remote ?? task?.remote;
    final remote = peer?.peerId;
    final target = (computer, chat?.sessionId, task?.projectId, agent, remote);
    if (target == _target) return;
    _target = target;
    _commands = [];
    _loading = true;
    _incomplete = false;
    final request = chat != null && !picking
        ? ListCommands(sessionId: chat.sessionId)
        // 话题沿用主对话的 Agent 时按主对话查，Agent 在别的电脑上也能查到。
        : task?.main != null && (agent == null || agent == task!.main!.runtimeId)
        ? ListCommands(sessionId: task!.main!.id)
        : peer != null && !computer.supportsRemotes
        ? const ListCommands()
        : ListCommands(projectId: session?.projectId ?? task?.projectId, runtimeId: agent, remote: peer);
    if (remote != null && computer.supportsRemotes) _read(const ListCommands(), local: true);
    _read(request);
  }

  Future<void> _read(ListCommands request, {bool local = false}) async {
    final target = _target;
    CommandList result;
    try {
      result = await widget.computer.client.request<CommandList>(request);
    } on Exception {
      result = const CommandList(commands: [], incomplete: true);
    }
    if (!mounted || target != _target || !_loading) return;
    setState(() {
      if (!local || result.incomplete != true) {
        _commands = result.commands
            .where((c) => c.source != InputCommandSource.tenon && (c.text?.isNotEmpty ?? false))
            .toList();
      }
      if (!local) {
        _loading = false;
        _incomplete = result.incomplete == true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final chat = widget.chat;
    final sizes = context.sizes;
    final colors = context.colors;
    final session = chat?.session;
    final harness = chat == null
        ? widget.task!.runtime?.harness
        : session == null
        ? null
        : chat.handoff.runtime?.harness ?? chat.runtime?.harness;
    final agent = harness == null || harness.isEmpty
        ? s.commandAssistant
        : harness[0].toUpperCase() + harness.substring(1);
    final commands = [
      if (chat != null) InputCommand(source: .tenon, name: 'new', description: s.commandNew),
      if (chat?.running == true) InputCommand(source: .tenon, name: 'stop', description: s.commandStop),
      ..._commands,
    ];
    final options = _filter(commands, widget.query, s, _loading);
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    return LookupList(
      key: widget.menu,
      label: s.commandMenu,
      query: widget.query,
      loading: _loading,
      best: options.indexWhere((o) => o.rank == 0),
      note: _loading
          ? s.commandLoading
          : _incomplete
          ? s.commandIncomplete
          : options.isEmpty
          ? s.commandNone
          : null,
      rows: [
        for (final option in options)
          LookupRow(
            (option.command.source, option.command.text ?? option.command.name),
            switch (option.command.source) {
              .tenon => s.commandTenon,
              .plugin => s.commandPlugin,
              .runtime => s.commandRuntime(agent),
              .skill => s.commandSkill,
            },
            () => widget.pick(option.command),
            Wrap(
              crossAxisAlignment: landscape ? WrapCrossAlignment.center : WrapCrossAlignment.start,
              spacing: landscape ? SpaceTokens.space12 : 0,
              children: [
                SizedBox(
                  width: landscape ? null : double.infinity,
                  child: Text('/${option.command.name}', style: sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
                ),
                if (option.description case final description?)
                  Text(description, style: sizes.meta(colors.textSecondary)),
                if (option.command.argumentHint case final hint?) Text(hint, style: sizes.meta(colors.textTertiary)),
              ],
            ),
          ),
      ],
    );
  }
}

class LookupRow {
  const LookupRow(this.id, this.group, this.pick, this.child);
  final Object id;
  final String group;
  final VoidCallback pick;
  final Widget child;
}

/// 命令和 @ 共用分组、触摸区域和外接键盘。异步结果到达后仍选中原来那一项。
class LookupList extends StatefulWidget {
  const LookupList({
    super.key,
    required this.label,
    required this.query,
    required this.loading,
    required this.rows,
    this.best = 0,
    this.note,
  });
  final String label;
  final String query;
  final bool loading;
  final List<LookupRow> rows;
  final int best;
  final String? note;

  @override
  State<LookupList> createState() => LookupListState();
}

class LookupListState extends State<LookupList> {
  final _selected = GlobalKey();
  Object? _chosen;

  int get _current {
    final index = widget.rows.indexWhere((o) => o.id == _chosen);
    return index < 0 ? (widget.best < 0 ? 0 : widget.best) : index;
  }

  @override
  void didUpdateWidget(LookupList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query) _chosen = null;
  }

  bool select(int delta) {
    final rows = widget.rows;
    if (rows.isEmpty) return widget.loading;
    if (delta == 0) {
      rows[_current].pick();
    } else {
      setState(() => _chosen = rows[(_current + delta) % rows.length].id);
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final rows = widget.rows;
    if (rows.isEmpty && widget.note == null) return const SizedBox.shrink();
    if (current > 0 || _chosen != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_selected.currentContext case final context?) Scrollable.ensureVisible(context, alignment: 0.5);
      });
    }
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    Widget note(String text) => Padding(
      padding: EdgeInsets.symmetric(
        horizontal: SpaceTokens.space12,
        vertical: landscape ? SpaceTokens.space4 : SpaceTokens.space8,
      ),
      child: Text(text, style: context.sizes.meta(context.colors.textSecondary)),
    );
    return Semantics(
      label: widget.label,
      child: SingleChildScrollView(
        primary: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, row) in rows.indexed) ...[
              if (index == 0 || rows[index - 1].group != row.group) note(row.group),
              InkWell(
                onTap: row.pick,
                child: Ink(
                  key: index == current ? _selected : null,
                  color: index == current ? context.colors.selected : null,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space12, vertical: SpaceTokens.space8),
                    alignment: Alignment.centerLeft,
                    child: row.child,
                  ),
                ),
              ),
            ],
            if (widget.note case final message?) note(message),
          ],
        ),
      ),
    );
  }
}
