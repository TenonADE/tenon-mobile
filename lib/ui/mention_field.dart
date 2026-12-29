import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../state/computer.dart';
import '../state/conversation.dart';
import '../state/message_input.dart';
import 'app_shell.dart';
import 'command_menu.dart';
import 'partner_row.dart';
import 'theme.dart';

/// 消息里 `@搭档` 的样式。
TextStyle mentionStyle(Color color) => TextStyle(color: color, fontWeight: FontWeight.w600);

/// 能查找命令和搭档的输入框。菜单从当前电脑读取，选中的命令只替换命令名。
///
/// 传给 [builder] 的是焦点和菜单里“@ 搭档”做的事。电脑上没有搭档时后一个为 null，键入 `@` 也不列出。
class MentionField extends StatefulWidget {
  const MentionField(
    this.computer,
    this.input, {
    super.key,
    required this.enabled,
    required this.onSend,
    required this.builder,
    this.chat,
    this.onQueue,
  });

  final Computer computer;
  final Conversation? chat;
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

  /// 正在查找的 `@` 和相符的搭档，没有相符的就不列出。
  ({int start, List<Partner> found})? _lookup() {
    final at = mentionAt(_input);
    if (at?.start != _dismissed) _dismissed = null;
    if (at == null || _dismissed != null || !widget.enabled || !_focus.hasFocus) return null;
    final found = [
      for (final partner in widget.computer.partners ?? const <Partner>[])
        if (partner.name.toLowerCase().contains(at.query)) partner,
    ];
    return found.isEmpty ? null : (start: at.start, found: found);
  }

  final _menu = GlobalKey<CommandMenuState>();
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
        setState(() => _closed = _input.value);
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
    if (event is KeyDownEvent && _lookup() == null) {
      final queue = keyboard.isMetaPressed || keyboard.isControlPressed;
      (queue && widget.onQueue != null ? widget.onQueue : widget.onSend())?.call();
    }
    return KeyEventResult.handled;
  }

  void _dismiss(int start) => setState(() => _dismissed = start);

  /// 在光标处写一个 `@`，列出全部搭档。
  void _start() {
    final TextEditingValue(:text, :selection) = _input.value;
    final range = selection.isValid ? selection : TextSelection.collapsed(offset: text.length);
    final before = range.textBefore(text);
    _write(before.isEmpty || before.trimRight() != before ? '$before@' : '$before @', range.textAfter(text));
  }

  void _pick(int start, Partner partner) {
    final TextEditingValue(:text, :selection) = _input.value;
    final Partner(:id, :name) = partner;
    _input.partners = [
      for (final other in _input.partners)
        if (other.id != id) other,
      PartnerRef(id: id, name: name),
    ];
    _write('${text.substring(0, start)}@$name ', selection.textAfter(text).replaceFirst(RegExp('^ '), ''));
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
        final lookup = command == null ? _lookup() : null;
        final none = widget.computer.partners?.isEmpty ?? true;
        void mention() => lookup == null ? _start() : _dismiss(lookup.start);
        return OverlayPortal.overlayChildLayoutBuilder(
          controller: _portal,
          overlayChildBuilder: (context, info) => command != null
              ? _list(context, info, CommandMenu(widget.computer, widget.chat, command.query, _pickCommand, key: _menu))
              : lookup == null
              ? const SizedBox.shrink()
              : _list(
                  context,
                  info,
                  ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    children: [
                      for (final partner in lookup.found)
                        PartnerRow(
                          partner,
                          runtime: widget.computer.runtimeById(partner.runtimeId),
                          onTap: () => _pick(lookup.start, partner),
                        ),
                    ],
                  ),
                ),
          child: CallbackShortcuts(
            bindings: {
              if (lookup != null) const SingleActivator(LogicalKeyboardKey.escape): () => _dismiss(lookup.start),
            },
            child: widget.builder(_focus, none ? null : mention),
          ),
        );
      },
    );
  }

  Widget _list(BuildContext context, OverlayChildLayoutInfo info, Widget content) {
    const gap = 6.0;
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
              constraints: BoxConstraints(maxHeight: min(280, max(0, room - gap * 2))),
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
