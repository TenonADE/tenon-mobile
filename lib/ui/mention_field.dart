import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/message_input.dart';
import 'partner_row.dart';
import 'theme.dart';

/// 消息里 `@搭档` 的样式。
TextStyle mentionStyle(TenonColors colors) => TextStyle(color: colors.link, fontWeight: FontWeight.w600);

/// 能 `@搭档` 的输入框，[builder] 画输入框本身。写到 `@` 时在旁边列出 [computer] 上名字相符的搭档。
///
/// 电脑上没有搭档时，传给 [builder] 的 @ 按钮为 null，键入 `@` 也不列出。
class MentionField extends StatefulWidget {
  const MentionField(
    this.computer,
    this.input, {
    super.key,
    required this.enabled,
    required this.builder,
    this.below = false,
  });

  final Computer computer;
  final MessageInput input;
  final bool enabled;

  /// 列表放在输入框下面，否则在上面。
  final bool below;
  final Widget Function(FocusNode focus, Widget? button) builder;

  @override
  State<MentionField> createState() => _MentionFieldState();
}

class _MentionFieldState extends State<MentionField> {
  final _focus = FocusNode();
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
    _input.mentionStyle = mentionStyle(context.colors);
    return ListenableBuilder(
      listenable: Listenable.merge([_input, _focus]),
      builder: (context, _) {
        final lookup = _lookup();
        return OverlayPortal.overlayChildLayoutBuilder(
          controller: _portal,
          overlayChildBuilder: (context, info) =>
              lookup == null ? const SizedBox.shrink() : _list(context, info, lookup.start, lookup.found),
          child: CallbackShortcuts(
            bindings: {
              if (lookup != null) const SingleActivator(LogicalKeyboardKey.escape): () => _dismiss(lookup.start),
            },
            child: widget.builder(
              _focus,
              widget.computer.partners?.isEmpty ?? true
                  ? null
                  : IconButton(
                      onPressed: !widget.enabled
                          ? null
                          : lookup == null
                          ? _start
                          : () => _dismiss(lookup.start),
                      tooltip: Strings.of(context).mentionPartner,
                      style: IconButton.styleFrom(
                        fixedSize: const Size.square(44),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        foregroundColor: context.colors.textSecondary,
                      ),
                      icon: Icon(PhosphorIcons.at, size: context.sizes.iconToolbar),
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget _list(BuildContext context, OverlayChildLayoutInfo info, int start, List<Partner> found) {
    const gap = 6.0;
    final colors = context.colors;
    final screen = MediaQuery.of(context);
    final field = MatrixUtils.transformRect(info.childPaintTransform, Offset.zero & info.childSize);
    final room = widget.below
        ? info.overlaySize.height - max(screen.viewInsets.bottom, screen.padding.bottom) - field.bottom
        : field.top - screen.padding.top;
    return Stack(
      children: [
        Positioned(
          left: field.left,
          width: field.width,
          top: widget.below ? field.bottom + gap : null,
          bottom: widget.below ? null : info.overlaySize.height - field.top + gap,
          // 点列表不算点在输入框外面，键盘不收起。
          child: TextFieldTapRegion(
            child: Container(
              constraints: BoxConstraints(maxHeight: min(280, max(0, room - gap * 2))),
              decoration: BoxDecoration(borderRadius: TenonRadius.lg, boxShadow: colors.shadow2),
              child: Material(
                color: colors.raised,
                borderRadius: TenonRadius.lg,
                clipBehavior: Clip.antiAlias,
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  children: [
                    for (final partner in found)
                      PartnerRow(
                        partner,
                        runtime: widget.computer.runtimeById(partner.runtimeId),
                        onTap: () => _pick(start, partner),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
