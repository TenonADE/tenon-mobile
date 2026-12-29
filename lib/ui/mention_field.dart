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

/// 消息里 `@名字` 的样式。
TextStyle mentionStyle(Color color) => TextStyle(color: color, fontWeight: FontWeight.w600);

bool hasSessionOrFileLookup(Computer computer) =>
    computer.client.supports((f) => f.sessionCollaboration) ||
    computer.client.supports((f) => f.fileSearch) ||
    computer.client.supports((f) => f.remoteProjects);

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

  final Widget Function(FocusNode focus, VoidCallback? mention) builder;

  @override
  State<MentionField> createState() => _MentionFieldState();
}

class _MentionFieldState extends State<MentionField> {
  late final _focus = FocusNode(onKeyEvent: _onKey);
  final _portal = OverlayPortalController()..show();

  /// 列表被关掉的那个 `@` 的位置，接着写它后面的内容时不再列出。
  int? _dismissed;

  MessageInput get _input => widget.input;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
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
    _input.text = after.trimLeft();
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
    if (session != null) _input.mention(session, at.start);
    _write('${text.substring(0, at.start)}$value ', selection.textAfter(text).replaceFirst(RegExp('^ '), ''));
  }

  void _write(String before, String after) {
    _input.value = TextEditingValue(
      text: before + after,
      selection: TextSelection.collapsed(offset: before.length),
    );
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    _input.mentionStyle = mentionStyle(context.colors.link);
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
          child: widget.builder(_focus, none ? null : mention),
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
