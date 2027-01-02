import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/message_input.dart';
import '../state/new_task.dart';
import 'app_shell.dart';
import 'command_menu.dart';
import 'mention_menu.dart';
import 'theme.dart';
import 'tokens.gen.dart';

bool hasSessionOrFileLookup(Computer computer) =>
    computer.all().any((c) => c.workbenchEnabled) ||
    computer.client.supports((f) => f.sessionCollaboration) ||
    computer.client.supports((f) => f.fileSearch) ||
    computer.client.supports((f) => f.remoteProjects);

typedef FieldSuggestion = ({String text, VoidCallback accept});

/// 能查找命令、搭档、对话和文件的输入框。菜单从当前电脑读取，选中的命令只替换命令名。
class MentionField extends StatefulWidget {
  const MentionField(
    this.computer,
    this.input, {
    super.key,
    required this.enabled,
    required this.onSend,
    required this.builder,
    this.chat,
    this.task,
    this.onQueue,
  });

  final Computer computer;
  final Conversation? chat;
  final NewTask? task;
  final VoidCallback? onQueue;
  final MessageInput input;
  final bool enabled;

  /// 发送按钮现在做的事，不能发送时返回 null。外接键盘按 ⌘ 或 Ctrl 加 Enter 时用。
  final VoidCallback? Function() onSend;

  final Widget Function(FocusNode focus, VoidCallback? mention, FieldSuggestion? suggestion) builder;

  @override
  State<MentionField> createState() => _MentionFieldState();
}

class _MentionFieldState extends State<MentionField> {
  late final _focus = FocusNode(onKeyEvent: _onKey);
  final _portal = OverlayPortalController()..show();

  /// 列表被关掉的那个 `@` 的位置，接着写它后面的内容时不再列出。
  int? _dismissed;

  MessageInput get _input => widget.input;

  late final _changes = Listenable.merge([widget.chat, widget.computer, _input]);
  AppLifecycleListener? _lifecycle;
  bool _onTop = false;
  SuggestInput? _request;
  String? _suggestion;

  @override
  void initState() {
    super.initState();
    _input.addListener(_takeFocus);
    _takeFocus();
    if (widget.chat != null) {
      _changes.addListener(_updateSuggestion);
      _lifecycle = AppLifecycleListener(onStateChange: (_) => _updateSuggestion());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.chat == null) return;
    _onTop = ModalRoute.isCurrentOf(context) == true && !AppShell.coveredOf(context);
    _updateSuggestion();
  }

  @override
  void dispose() {
    _input.removeListener(_takeFocus);
    _lifecycle?.dispose();
    if (widget.chat != null) _changes.removeListener(_updateSuggestion);
    _focus.dispose();
    super.dispose();
  }

  void _takeFocus() {
    if (_input.takeFocus()) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
  }

  String? get _eligibleTurn {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!_onTop || state != null && state != AppLifecycleState.resumed) return null;
    return widget.chat?.suggestionTurnId;
  }

  void _updateSuggestion() {
    final turnId = _eligibleTurn;
    if (turnId == _request?.turnId) return;
    _request = null;
    if (_suggestion != null) setState(() => _suggestion = null);
    if (turnId == null) return;
    final request = _request = SuggestInput(sessionId: widget.chat!.sessionId, turnId: turnId);
    // 发送时草稿和队列会接连变化。同一轮清空再输入，也只认最后一次请求。
    scheduleMicrotask(() async {
      // 选 /new 会先清空草稿再打开新页，这时 [_onTop] 还没更新。
      if (!mounted || _request != request || !ModalRoute.of(context)!.isCurrent) return;
      try {
        final result = await widget.computer.client.request<InputSuggestion>(request);
        if (mounted && _request == request && result.text?.isNotEmpty == true) {
          setState(() => _suggestion = result.text);
        }
      } on Exception {
        // 没有建议时保留默认提示。
      }
    });
  }

  void _acceptSuggestion() {
    final text = _suggestion;
    if (text != null && _eligibleTurn == _request?.turnId) _write(text, '');
  }

  final _menu = GlobalKey<LookupListState>();
  TextEditingValue? _closed;

  void _pickCommand(InputCommand command) {
    final at = commandAt(_input.value);
    if (at == null) return;
    final after = _input.text.substring(at.end);
    if (command.source != InputCommandSource.tenon) {
      _write('${command.text} ', after.replaceFirst(RegExp('^ '), ''));
      return;
    }
    _write('', after.trimLeft());
    if (command.name == 'new') AppShell.of(context).startNew();
    if (command.name == 'stop') widget.chat?.stop();
  }

  /// 只处理外接键盘，软键盘的换行照常由输入法处理。
  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final enter = key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter;
    if (keyboard.isShiftPressed || keyboard.isAltPressed) return KeyEventResult.ignored;
    if (_input.value.composing.isValid) {
      return enter && (keyboard.isControlPressed || keyboard.isMetaPressed)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (_menu.currentState case final menu? when event is KeyDownEvent) {
      if (key == LogicalKeyboardKey.escape) {
        setState(() {
          _dismissed = mentionAt(_input)?.start;
          _closed = _input.value;
        });
        return KeyEventResult.handled;
      }
      final delta = key == LogicalKeyboardKey.arrowDown
          ? 1
          : key == LogicalKeyboardKey.arrowUp
          ? -1
          : enter || key == LogicalKeyboardKey.tab
          ? 0
          : null;
      if (delta != null && menu.select(delta)) return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab && !keyboard.isControlPressed && !keyboard.isMetaPressed && _suggestion != null) {
      if (event is KeyDownEvent) _acceptSuggestion();
      return KeyEventResult.handled;
    }
    if (!enter) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      final queue = keyboard.isMetaPressed || keyboard.isControlPressed;
      (queue && widget.onQueue != null ? widget.onQueue : widget.onSend())?.call();
    }
    return KeyEventResult.handled;
  }

  void _dismiss(int start) => setState(() => _dismissed = start);

  /// 在光标处写一个 `@`，列出候选。
  void _start() {
    final TextEditingValue(:text, :selection) = _input.value;
    final range = selection.isValid ? selection : TextSelection.collapsed(offset: text.length);
    final before = range.textBefore(text);
    _write(before.isEmpty || before.trimRight() != before ? '$before@' : '$before @', range.textAfter(text));
  }

  void _pick(String value, {Partner? partner, SessionMention? session}) {
    final at = mentionAt(_input);
    if (at == null) return;
    final TextEditingValue(:text, :selection) = _input.value;
    if (partner != null) _input.partners = [..._input.partners, PartnerRef(id: partner.id, name: partner.name)];
    _write(
      '${text.substring(0, at.start)}$value ',
      selection.textAfter(text).replaceFirst(RegExp('^ '), ''),
      session?.at(at.start),
    );
  }

  void _write(String before, String after, [SessionMention? picked]) {
    _input.edit(
      TextEditingValue(
        text: before + after,
        selection: TextSelection.collapsed(offset: before.length),
      ),
      picked: picked,
    );
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    _input.mentionStyle = TextStyle(color: context.colors.link);
    return ListenableBuilder(
      listenable: Listenable.merge([_input, _focus]),
      builder: (context, _) {
        if (_input.value != _closed) _closed = null;
        final command =
            widget.enabled &&
                _focus.hasFocus &&
                _closed == null &&
                widget.computer.client.supports((f) => f.inputCommands)
            ? commandAt(_input.value)
            : null;
        final at = command == null && widget.enabled && _focus.hasFocus ? mentionAt(_input) : null;
        if (at?.start != _dismissed) _dismissed = null;
        final lookup = _dismissed == null ? at : null;
        final none = (widget.computer.partners?.isEmpty ?? true) && !hasSessionOrFileLookup(widget.computer);
        void mention() => lookup == null ? _start() : _dismiss(lookup.start);
        return OverlayPortal.overlayChildLayoutBuilder(
          controller: _portal,
          overlayChildBuilder: (context, info) => command != null
              ? _list(
                  context,
                  info,
                  CommandMenu(widget.computer, widget.chat, command.query, _pickCommand, _menu, task: widget.task),
                )
              : lookup == null
              ? const SizedBox.shrink()
              : _list(
                  context,
                  info,
                  MentionMenu(
                    widget.computer,
                    widget.chat,
                    _input,
                    lookup.query,
                    _pick,
                    _menu,
                    task: widget.task,
                    key: ObjectKey(widget.computer),
                  ),
                ),
          child: widget.builder(
            _focus,
            none ? null : mention,
            _suggestion == null ? null : (text: _suggestion!, accept: _acceptSuggestion),
          ),
        );
      },
    );
  }

  Widget _list(BuildContext context, OverlayChildLayoutInfo info, Widget content) {
    const gap = SpaceTokens.space4;
    final colors = context.colors;
    final screen = MediaQuery.of(context);
    final field = MatrixUtils.transformRect(info.childPaintTransform, Offset.zero & info.childSize);
    final room = field.top - screen.padding.top;
    return Stack(
      children: [
        Positioned(
          left: field.left,
          width: field.width,
          bottom: info.overlaySize.height - field.top + gap,
          // 点列表不算点在输入框外面，键盘不收起。
          child: TextFieldTapRegion(
            child: Container(
              constraints: BoxConstraints(maxHeight: min(context.sizes.rowTall * 4, max(0, room - gap * 2))),
              decoration: BoxDecoration(borderRadius: TenonRadius.lg, boxShadow: colors.shadow2),
              child: Material(
                color: colors.raised,
                borderRadius: TenonRadius.lg,
                clipBehavior: Clip.antiAlias,
                child: content,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
