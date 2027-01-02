import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart' show QuestionOption;

import '../l10n/strings.dart';
import '../state/conversation.dart';
import '../state/reply_ask.dart';
import '../state/reply_data.dart';
import 'choose.dart';
import 'line_icon.dart';
import 'question_card.dart';
import 'reply_view.dart';
import 'request_rows.dart';
import 'theme.dart';
import 'timeline_view.dart';

/// 卡片在哪条回复里、是第几张。
typedef AskPlace = ({String itemId, int index, ReplyAsk ask});

/// 回复里能操作的卡片。点选和填写都只改草稿，按发送才作为普通消息发出。答过、跳过或正在发时收成一行。
class ReplyAskCard extends StatefulWidget {
  const ReplyAskCard(this.place, {super.key, required this.source});

  final AskPlace place;

  /// 复制用的原文。
  final String source;

  @override
  State<ReplyAskCard> createState() => _ReplyAskCardState();
}

class _ReplyAskCardState extends State<ReplyAskCard> {
  @override
  Widget build(BuildContext context) {
    final (:itemId, :index, :ask) = widget.place;
    final scope = RequestScope.of(context);
    final draft = scope.conversation.askDraft(itemId, index, ask);
    return ListenableBuilder(
      listenable: Listenable.merge([scope.conversation, draft]),
      builder: (context, _) {
        final (:phase, :values) = scope.conversation.askState(itemId, index);
        return switch (phase) {
          AskPhase.view => ReplyFrame(title: ask.name, source: widget.source, child: AskView(ask.data)),
          AskPhase.open || AskPhase.writing => _open(context, scope, draft, phase == AskPhase.writing),
          _ => _row(context, phase, values),
        };
      },
    );
  }

  Widget _open(BuildContext context, RequestScope scope, AskDraft draft, bool writing) {
    final strings = Strings.of(context);
    final (:itemId, index: _, :ask) = widget.place;
    final conversation = scope.conversation;
    final values = draft.value;
    final ready = ask.ready(values);
    final message = ready ? ask.message(values) : '';
    final block = scope.online ? conversation.askBlock : AskBlock.offline;
    final note = switch (block) {
      null => null,
      // 短暂断线时和输入框一样不提示。
      AskBlock.offline => scope.buffering || conversation.showLive ? null : strings.replyOffline,
      AskBlock.question => strings.replyQuestion,
      AskBlock.handoff => strings.replyHandoff,
    };
    return SelectionContainer.disabled(
      child: ReplyFrame(
        title: ask.name,
        source: widget.source,
        child: _Fields(
          ask.data,
          values: values,
          onChanged: writing ? null : draft.put,
          note: writing ? null : note,
          label: switch (conversation.mode(message, false)) {
            SendMode.steer => strings.steer,
            SendMode.queue => strings.queueAction,
            SendMode.send => strings.send,
          },
          onSend: writing || !ready || block != null
              ? null
              : () {
                  _leave();
                  context.findAncestorStateOfType<TimelineViewState>()?.follow();
                  conversation.sendAsk(itemId, message);
                },
        ),
      ),
    );
  }

  /// 发送后卡片收起，焦点默认退回上一个控件。外接键盘一路切过来时那是审批按钮，连按或按住回车会误批，所以先放掉焦点。
  void _leave() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus?.context?.findAncestorStateOfType<_ReplyAskCardState>() == this) focus!.unfocus();
  }

  Widget _row(BuildContext context, AskPhase phase, List<String>? values) {
    final strings = Strings.of(context);
    final (:itemId, :index, :ask) = widget.place;
    final id = '$itemId/ask/$index';
    final text = values == null ? ask.name : ask.summary(values, ' · ');
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: AnsweredRow(
          id,
          title: switch (phase) {
            AskPhase.skipped => strings.replySkipped(text),
            AskPhase.sending => strings.replySending(text),
            AskPhase.queued => strings.replyQueued(text),
            _ => text,
          },
          answer: '',
          skipped: phase == AskPhase.skipped,
          pending: phase == AskPhase.sending || phase == AskPhase.queued,
          onTap: () {
            context.findAncestorStateOfType<TimelineViewState>()?.toggle(context, 'answer:$id');
            setState(() {});
          },
          children: [AskView(ask.data, values: values, inset: false)],
        ),
      ),
    );
  }
}

/// 只供查看的选项或字段。[values] 是给过的回答，[inset] 表示左右留白。
class AskView extends StatelessWidget {
  const AskView(this.data, {super.key, this.values, this.inset = true});

  final ReplyData data;
  final List<String>? values;
  final bool inset;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    final meta = sizes.meta(colors.textSecondary);
    return Padding(
      padding: inset ? const EdgeInsets.fromLTRB(12, 0, 12, 12) : EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          if (data.kind == ReplyKind.choice)
            for (final (at, row) in data.rows.indexed)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            text: row.first,
                            children: [
                              if (at == data.recommended) TextSpan(text: '  ${strings.batchRecommended}', style: meta),
                            ],
                          ),
                          style: sizes.ui(colors.textPrimary),
                        ),
                        if (row.elementAtOrNull(1) case final detail? when detail.isNotEmpty) Text(detail, style: meta),
                      ],
                    ),
                  ),
                  if (values?.first == row.first) LineIcon(LineIcons.check, size: sizes.icon, color: colors.link),
                ],
              )
          else
            for (final (at, field) in data.fields.indexed)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(field.label, style: meta),
                  Text(
                    [
                      ...values == null ? [field.value, field.options.join(' / '), field.hint] : [values![at]],
                      '—',
                    ].firstWhere((text) => text.isNotEmpty),
                    style: sizes.ui(colors.textPrimary),
                  ),
                ],
              ),
        ],
      ),
    );
  }
}

/// 生成中的骨架，写完的选项和字段先显示，按钮的位置先留着。
class AskBlank extends StatelessWidget {
  const AskBlank(this.data, {super.key});

  final ReplyData data;

  @override
  Widget build(BuildContext context) => SelectionContainer.disabled(
    child: _Fields(data, values: [for (final field in data.fields) field.value], label: Strings.of(context).send),
  );
}

class _Fields extends StatelessWidget {
  const _Fields(this.data, {required this.values, this.onChanged, this.note, required this.label, this.onSend});

  final ReplyData data;
  final List<String> values;

  /// 为 null 时不能改。
  final void Function(int index, String value)? onChanged;

  /// 现在不能发送的原因。
  final String? note;
  final String label;
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    final onChanged = this.onChanged;
    final choice = data.kind == ReplyKind.choice;
    final send = ActionButton(label, primary: true, color: colors.input, onPressed: onSend);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: choice ? 6 : 12,
        children: [
          if (data.rows.isEmpty)
            const ReplyBlank()
          else if (choice)
            for (final (at, row) in data.rows.indexed)
              OptionTile(
                QuestionOption(
                  id: '$at',
                  label: row.first,
                  description: switch (row.elementAtOrNull(1)) {
                    final detail? when detail.isNotEmpty => detail,
                    _ => null,
                  },
                ),
                fill: colors.raised,
                badge: at == data.recommended ? strings.batchRecommended : null,
                multiple: false,
                selected: values.firstOrNull == row.first,
                onTap: onChanged == null ? null : () => onChanged(0, row.first),
              )
          else
            for (final (at, field) in data.fields.indexed)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  ExcludeSemantics(
                    child: Text.rich(
                      TextSpan(
                        text: field.label,
                        children: [
                          if (field.required)
                            TextSpan(
                              text: ' *',
                              style: TextStyle(color: colors.error),
                            ),
                        ],
                      ),
                      style: sizes.meta(colors.textSecondary),
                    ),
                  ),
                  _Slot(field, value: values[at], onChanged: onChanged == null ? null : (text) => onChanged(at, text)),
                ],
              ),
          if (note case final note?)
            Semantics(liveRegion: true, child: Text(note, style: sizes.meta(colors.textSecondary))),
          // 窄屏占满一行，方便单手点，宽屏按文字宽度靠右。
          LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth < 480
                ? send
                : Align(
                    alignment: Alignment.centerRight,
                    heightFactor: 1,
                    child: SizedBox(width: send.widthIn(context) + 28, child: send),
                  ),
          ),
        ],
      ),
    );
  }
}

/// 表单里的一格。平时只是一行文字，点到时才建输入框，消息流里有多张表单也不拖慢滑动。
class _Slot extends StatefulWidget {
  const _Slot(this.field, {required this.value, required this.onChanged});

  final ReplyField field;
  final String value;
  final ValueChanged<String>? onChanged;

  @override
  State<_Slot> createState() => _SlotState();
}

class _SlotState extends State<_Slot> {
  /// 正在填写时才有。
  ({TextEditingController text, FocusNode focus})? _editing;

  @override
  void dispose() {
    _release(_editing);
    super.dispose();
  }

  static void _release(({TextEditingController text, FocusNode focus})? editing) {
    editing?.text.dispose();
    editing?.focus.dispose();
  }

  /// 光标在别处时 autofocus 不生效，要主动要焦点。输入框放进页面时才真正拿到，和上一格失去焦点在同一次里，键盘不会收起再弹出。
  void _edit() =>
      setState(() => _editing = (text: TextEditingController(text: widget.value), focus: FocusNode()..requestFocus()));

  void _done() {
    final editing = _editing;
    setState(() => _editing = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => _release(editing));
  }

  void _pick() {
    final _Slot(:field, :value, :onChanged) = widget;
    choose(
      context,
      field.label,
      () => [
        for (final option in field.options)
          (title: option, detail: null, selected: option == value, danger: false, onTap: () => onChanged!(option)),
      ],
      listenable: const AlwaysStoppedAnimation(0),
    );
  }

  @override
  Widget build(BuildContext context) {
    final _Slot(:field, :value, :onChanged) = widget;
    final colors = context.colors;
    final sizes = context.sizes;
    final style = sizes.input(sizes.ui(colors.textPrimary));
    final select = field.options.isNotEmpty;
    final hint = field.hint.isEmpty && select ? Strings.of(context).replyPick : field.hint;
    if (_editing case (:final text, :final focus) when onChanged != null) {
      return Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          if (!focused && mounted) _done();
        },
        child: Semantics(
          label: field.label,
          child: TextField(
            controller: text,
            focusNode: focus,
            maxLength: ReplyAsk.maxText,
            onChanged: onChanged,
            style: style,
            decoration: colors.inputDecoration(hint: hint, fill: colors.raised).copyWith(counterText: ''),
          ),
        ),
      );
    }
    return Semantics(
      button: select,
      textField: !select,
      label: field.label,
      child: Material(
        // 和选择卡的选项同一种底色，不能改时才变灰。
        color: onChanged == null ? colors.input : colors.raised,
        borderRadius: TenonRadius.md,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onChanged == null
              ? null
              : select
              ? _pick
              : _edit,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            // 左右比输入框的内边距多 4，和它画外框时让出的一样，点开后文字不跳动。
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Text(
                    value.isEmpty ? hint : value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: value.isEmpty ? style.copyWith(color: colors.textTertiary) : style,
                  ),
                ),
                if (select) LineIcon(LineIcons.caretDown, size: sizes.icon, color: colors.textTertiary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
