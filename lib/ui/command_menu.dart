import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/conversation.dart';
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
  const CommandMenu(this.computer, this.chat, this.query, this.pick, {super.key});
  final Computer computer;
  final Conversation? chat;
  final String query;
  final ValueChanged<InputCommand> pick;

  @override
  State<CommandMenu> createState() => CommandMenuState();
}

class CommandMenuState extends State<CommandMenu> {
  final _selected = GlobalKey();
  List<_Option> _options = [];
  int? _index;
  int get _current => _index ?? _options.indexWhere((o) => o.rank == 0).clamp(0, _options.length);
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
    if (widget.query != oldWidget.query) _index = null;
    _load();
  }

  void _load() {
    final computer = widget.computer;
    final chat = widget.chat;
    final session = chat?.session;
    final task = chat == null ? computer.newTask : null;
    final remote = session?.remote?.peerId;
    final target = (computer, chat?.sessionId, task?.project?.id, session?.runtimeId ?? task?.runtime?.id, remote);
    if (target == _target) return;
    _target = target;
    _commands = [];
    _index = null;
    _loading = true;
    _incomplete = false;
    final request = chat != null
        ? ListCommands(sessionId: chat.sessionId)
        : ListCommands(projectId: task!.project?.id, runtimeId: task.runtime?.id);
    if (remote != null) _read(const ListCommands(), local: true);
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
      _index = null;
    });
  }

  bool select(int delta) {
    if (_options.isEmpty) return _loading;
    if (delta == 0) {
      widget.pick(_options[_current].command);
    } else {
      setState(() => _index = (_current + delta) % _options.length);
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final chat = widget.chat;
    final sizes = context.sizes;
    final colors = context.colors;
    final session = chat?.session;
    final harness = chat == null
        ? widget.computer.newTask.runtime?.harness
        : session == null
        ? null
        : chat.runtime?.harness;
    final agent = harness == null || harness.isEmpty
        ? s.commandAssistant
        : harness[0].toUpperCase() + harness.substring(1);
    final commands = [
      if (chat != null) InputCommand(source: .tenon, name: 'new', description: s.commandNew),
      if (chat?.running == true) InputCommand(source: .tenon, name: 'stop', description: s.commandStop),
      ..._commands,
    ];
    _options = _filter(commands, widget.query, s, _loading);
    if (_index != null && _index! >= _options.length) _index = null;
    final current = _current;
    if (current > 0 || _index != null) {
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
      child: Text(text, style: sizes.meta(colors.textSecondary)),
    );
    return Semantics(
      label: s.commandMenu,
      child: SingleChildScrollView(
        primary: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, option) in _options.indexed) ...[
              if (index == 0 || _options[index - 1].command.source != option.command.source)
                note(switch (option.command.source) {
                  .tenon => s.commandTenon,
                  .plugin => s.commandPlugin,
                  .runtime => s.commandRuntime(agent),
                  .skill => s.commandSkill,
                }),
              InkWell(
                onTap: () => widget.pick(option.command),
                child: Ink(
                  key: index == current ? _selected : null,
                  color: index == current ? colors.selected : null,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space12, vertical: SpaceTokens.space8),
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      direction: Axis.horizontal,
                      crossAxisAlignment: landscape ? WrapCrossAlignment.center : WrapCrossAlignment.start,
                      spacing: landscape ? SpaceTokens.space12 : 0,
                      children: [
                        SizedBox(
                          width: landscape ? null : double.infinity,
                          child: Text(
                            '/${option.command.name}',
                            style: sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                          ),
                        ),
                        if (option.description case final description?)
                          Text(description, style: sizes.meta(colors.textSecondary)),
                        if (option.command.argumentHint case final hint?)
                          Text(hint, style: sizes.meta(colors.textTertiary)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            if (_loading)
              note(s.commandLoading)
            else if (_incomplete)
              note(s.commandIncomplete)
            else if (_options.isEmpty)
              note(s.commandNone),
          ],
        ),
      ),
    );
  }
}
