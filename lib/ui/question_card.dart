import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/strings.dart';
import '../state/reply.dart';
import '../state/timeline.dart';
import 'fold.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'request_rows.dart';
import 'step_rows.dart';
import 'theme.dart';
import 'timeline_view.dart';

typedef _Submit = Future<bool> Function(QuestionAnswer answer)?;

/// 提问：等待时可以作答，处理后显示问题和回答。
class QuestionCard extends StatelessWidget {
  const QuestionCard(this.item, {super.key});

  final QuestionItem item;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final QuestionItem(:status, :prompt, :elicitation) = item;
    if (!isWaiting(item)) return _Answered(item);
    final sessionId = RequestScope.of(context).conversation.sessionId;
    return RequestCard(
      itemId: item.id,
      content: item,
      title: strings.needsAnswer,
      canSkip: item.canSkip == true && !item.secret && elicitation == null,
      notes: [
        if (elicitation case McpForm(:final serverName) || McpUrl(:final serverName)) strings.mcpServer(serverName),
      ],
      prompt: prompt,
      body: (reply, send) {
        final _Submit submit = send == null
            ? null
            : (answer) => send(AnswerQuestion(sessionId: sessionId, questionId: item.id, answer: answer));
        return switch (elicitation) {
          null => _plain(strings, reply, submit),
          final McpForm form => _form(context, reply, form, submit),
          McpUrl(:final url) => _url(context, reply, url, submit),
        };
      },
    );
  }

  /// 选项和自由输入可以同时使用。
  List<Widget> _plain(Strings strings, Reply reply, _Submit submit) {
    final QuestionItem(:options, :multiSelect, :allowFreeText, :secret) = item;
    // 密文原样提交，不裁剪空白。
    final answer = QuestionAnswer(selected: [...reply.selected], text: secret ? reply.text : reply.text.trim());
    return [
      for (final option in options)
        OptionTile(
          option,
          multiple: multiSelect,
          selected: reply.selected.contains(option.id),
          onTap: reply.busy
              ? null
              : () => reply.update(() {
                  if (reply.selected.remove(option.id)) return;
                  if (!multiSelect) reply.selected.clear();
                  reply.selected.add(option.id);
                }),
        ),
      if (allowFreeText)
        _Input(
          initial: reply.text,
          hint: secret ? strings.answerSecretPlaceholder : strings.answerPlaceholder,
          secret: secret,
          readOnly: reply.busy,
          onChanged: (text) => reply.update(() => reply.text = text),
        ),
      ActionButton(
        multiSelect && reply.selected.isNotEmpty ? strings.submitSelected(reply.selected.length) : strings.submitAnswer,
        primary: true,
        onPressed: submit != null && isValidQuestionAnswer(item, answer) ? () => submit(answer) : null,
      ),
    ];
  }

  List<Widget> _form(BuildContext context, Reply reply, McpForm form, _Submit submit) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final content = formContent(form, reply.fields);
    final errors = {
      for (final MapEntry(:key, value: field) in form.fields.entries) key: _fieldError(strings, field, content[key]),
    };
    final answer = QuestionAnswer(selected: const ['accept'], text: '', mcpContent: content);
    void accept() {
      reply.update(() => reply.checked = true);
      if (errors.values.every((error) => error == null) && isValidQuestionAnswer(item, answer)) submit!(answer);
    }

    return [
      for (final MapEntry(:key, value: field) in form.fields.entries)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text.rich(
              TextSpan(
                text: field.label,
                children: [
                  if (field.required == true)
                    TextSpan(
                      text: ' *',
                      style: TextStyle(color: colors.error),
                    ),
                ],
              ),
              style: context.sizes.meta(colors.textPrimary, weight: FontWeight.w500),
            ),
            if (field.description case final description?)
              Text(description, style: context.sizes.meta(colors.textSecondary)),
            _Field(
              field,
              value: reply.fields[key],
              secret: item.secret,
              onChanged: reply.busy ? null : (value) => reply.update(() => reply.fields[key] = value),
            ),
            if (errors[key] case final error? when reply.checked) Text(error, style: context.sizes.meta(colors.error)),
          ],
        ),
      // 出错的字段可能在画面外，按钮旁边也要有反应。
      if (reply.checked && errors.values.any((error) => error != null))
        Text(strings.formInvalid, style: context.sizes.meta(colors.error)),
      _actions(strings, submit, accept: submit == null ? null : accept),
    ];
  }

  List<Widget> _url(BuildContext context, Reply reply, String raw, _Submit submit) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final url = safeUrl(raw);
    return [
      if (url == null)
        Text(strings.urlUnsafe, style: context.sizes.meta(colors.error))
      else ...[
        Text(strings.urlWillOpen(url.host), style: context.sizes.meta(colors.textPrimary)),
        SelectableText('$url', style: context.sizes.code(colors.textSecondary)),
      ],
      _actions(
        strings,
        submit,
        acceptLabel: strings.urlConfirm,
        accept: submit == null || url == null
            ? null
            : () async {
                final messenger = ScaffoldMessenger.of(context);
                // 先确认同意前往，电脑接受后才打开。断线后核对出的结果不会自动打开。
                if (await submit(const QuestionAnswer(selected: ['accept'], text: ''))) {
                  await openUrl(url, strings, messenger);
                }
              },
      ),
    ];
  }

  /// 允许和拒绝，只有请求给出的才显示。拒绝不带已填的内容。
  Widget _actions(Strings strings, _Submit submit, {String? acceptLabel, required VoidCallback? accept}) =>
      ActionButtons([
        for (final QuestionOption(:id) in item.options)
          if (id == 'accept')
            ActionButton(acceptLabel ?? strings.mcpAction(id), primary: true, onPressed: accept)
          else
            ActionButton(
              strings.mcpAction(id),
              onPressed: submit == null ? null : () => submit(QuestionAnswer(selected: [id], text: '')),
            ),
      ]);
}

/// 处理过的提问，或者回答交给了电脑、Agent 还没确认收到的。密文只说明不显示。
class _Answered extends StatelessWidget {
  const _Answered(this.item);

  final QuestionItem item;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final QuestionItem(:status, :prompt, :elicitation, :answer) = item;
    final expired = status == RequestStatus.expired;
    // 送达后电脑会改成已回答。没送达就结束的，把用户写的留在这里，可以选中复制。
    if (item.submission != null && status != RequestStatus.answered) {
      final written = item.secret ? strings.questionSecret : _answer(strings);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          InfoLine(
            expired ? LineIcons.warningCircle : LineIcons.clock,
            '${expired ? strings.questionUnconfirmed : strings.questionSubmitted} · $prompt',
            maxLines: null,
          ),
          if (written != null)
            Padding(
              padding: const EdgeInsets.only(left: 23),
              child: SelectableText(written, style: context.sizes.meta(context.colors.textBody)),
            ),
        ],
      );
    }
    if (item.skipped == true) {
      return AnsweredRow(
        item.id,
        title: strings.questionSkipped,
        answer: prompt,
        skipped: true,
        children: [Text(prompt, style: context.sizes.meta(context.colors.textSecondary))],
      );
    }
    if (expired) {
      return InfoLine(LineIcons.x, '${strings.requestExpired} · $prompt', detail: strings.requestExpiredReason);
    }
    final device = answeredElsewhere(item.answeredOn);
    final line = AnsweredRow(
      item.id,
      title: device == null ? strings.questionAnswered : strings.questionAnsweredOn(device),
      answer: item.secret ? strings.questionSecret : _answer(strings) ?? '',
      children: [Text(prompt, style: context.sizes.meta(context.colors.textSecondary))],
    );
    final url = elicitation is McpUrl && answer?.selected.firstOrNull == 'accept' ? safeUrl(elicitation.url) : null;
    if (url == null) return line;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        line,
        TextButton(onPressed: () => openUrl(url, strings, ScaffoldMessenger.of(context)), child: Text(strings.urlOpen)),
      ],
    );
  }

  String? _answer(Strings strings) {
    final answer = item.answer ?? item.submission?.answer;
    if (answer == null) return null;
    String label(List<QuestionOption>? options, Object? id) =>
        options?.where((option) => option.id == id).firstOrNull?.label ?? '$id';
    final selected = [
      for (final id in answer.selected) item.elicitation == null ? label(item.options, id) : strings.mcpAction(id),
    ];
    if (item.elicitation case McpUrl(:final url)) {
      final accepted = answer.selected.firstOrNull == 'accept';
      return [if (accepted) strings.urlConfirmed else ...selected, ?safeUrl(url)?.host].join(' · ');
    }
    final fields = switch (item.elicitation) {
      McpForm(:final fields) => fields,
      _ => const <String, McpFormField>{},
    };
    return [
      ...selected,
      if (answer.text.isNotEmpty) answer.text,
      for (final MapEntry(:key, :value) in (answer.mcpContent ?? const <String, Object?>{}).entries)
        '${fields[key]?.label ?? key}: ${switch (value) {
          final List<Object?> ids => [for (final id in ids) label(fields[key]?.options, id)].join(strings.listSeparator),
          final bool value => value ? strings.yes : strings.no,
          _ => label(fields[key]?.options, value),
        }}',
    ].join('\n');
  }
}

/// 回答过的提问收成一行，点开看原问题。
class AnsweredRow extends StatelessWidget {
  const AnsweredRow(
    this.id, {
    super.key,
    required this.title,
    required this.answer,
    required this.children,
    this.skipped = false,
    this.pending = false,
    this.onTap,
  });

  final bool skipped;

  /// 还没送到。
  final bool pending;

  /// 代替默认的展开。
  final VoidCallback? onTap;

  final String id;
  final String title;

  /// 没有内容时只写 [title]。
  final String answer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // “需要你”的弹层不在消息流里，原问题直接显示。
    final view = context.findAncestorStateOfType<TimelineViewState>();
    final foldId = 'answer:$id';
    final open = view?.isOpen(foldId) ?? true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FoldRow(
          id: view == null ? null : foldId,
          onTap: onTap,
          leading: SizedBox(
            width: 22,
            child: LineIcon(
              pending
                  ? LineIcons.clock
                  : skipped
                  ? LineIcons.skipForward
                  : LineIcons.checkCircle,
              size: 18,
              color: pending || skipped ? colors.textTertiary : colors.success,
            ),
          ),
          title: Text(
            answer.isEmpty || skipped && open
                ? title
                : Strings.of(context).questionAnswer(title, answer.replaceAll('\n', ' · ')),
            maxLines: open ? null : 1,
            overflow: open ? null : TextOverflow.ellipsis,
            style: context.sizes.meta(colors.textSecondary),
          ),
        ),
        Fold(
          open: open,
          builder: (_) => Padding(
            padding: const EdgeInsets.only(left: 31, bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: children),
          ),
        ),
      ],
    );
  }
}

/// 只接受 HTTP(S) 网址，不接受夹带用户名密码、容易看错域名的。
Uri? safeUrl(String raw) {
  final url = Uri.tryParse(raw);
  if (url == null || !(url.isScheme('https') || url.isScheme('http'))) return null;
  return url.host.isEmpty || url.userInfo.isNotEmpty ? null : url;
}

/// 用系统浏览器打开，打不开时提示。
Future<void> openUrl(Uri url, Strings strings, ScaffoldMessengerState messenger) async {
  try {
    if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
  } on PlatformException {
    // 和返回 false 一样，没有能打开它的应用。
  }
  messenger.showSnackBar(SnackBar(content: Text(strings.urlOpenFailed)));
}

/// 单个字段的错误，规则与桌面端一致。
String? _fieldError(Strings strings, McpFormField field, Object? value) {
  final McpFormField(:minimum, :maximum, :minLength, :maxLength, :minItems, :maxItems) = field;
  switch (value) {
    case null || '':
      return field.required == true ? strings.formRequired : null;
    case final num number:
      if (!number.isFinite) return strings.formNumber;
      if (field.kind == McpFormFieldKind.integer && (number % 1 != 0 || number.abs() > 9007199254740991)) {
        return strings.formInteger;
      }
      if (minimum != null && number < minimum) return strings.formMin('$minimum');
      if (maximum != null && number > maximum) return strings.formMax('$maximum');
    case final List<Object?> ids:
      if (minItems != null && ids.length < minItems) return strings.formMinItems(minItems);
      if (maxItems != null && ids.length > maxItems) return strings.formMaxItems(maxItems);
    case final String text when field.kind == McpFormFieldKind.string:
      final length = text.runes.length;
      if (minLength != null && length < minLength) return strings.formMinLength(minLength);
      if (maxLength != null && length > maxLength) return strings.formMaxLength(maxLength);
  }
  return null;
}

/// 表单里的一个字段。[onChanged] 为 null 时正在提交，不能改。
class _Field extends StatelessWidget {
  const _Field(this.field, {required this.value, required this.secret, required this.onChanged});

  final McpFormField field;
  final Object? value;
  final bool secret;
  final void Function(Object? value)? onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final onChanged = this.onChanged;
    final value = this.value;
    switch (field.kind) {
      case McpFormFieldKind.string || McpFormFieldKind.number || McpFormFieldKind.integer:
        return _Input(
          initial: value as String? ?? '',
          label: field.label,
          secret: secret,
          number: field.kind != McpFormFieldKind.string,
          readOnly: onChanged == null,
          onChanged: (text) => onChanged?.call(text),
        );
      case McpFormFieldKind.boolean:
        // 不预设取值，可选字段不选就省略。
        return Row(
          spacing: 8,
          children: [
            for (final option in [true, false])
              Expanded(
                child: OptionTile(
                  QuestionOption(id: '$option', label: option ? strings.yes : strings.no),
                  multiple: false,
                  selected: value == option,
                  onTap: onChanged == null ? null : () => onChanged(value == option ? null : option),
                ),
              ),
          ],
        );
      case McpFormFieldKind.select || McpFormFieldKind.multiSelect:
        final multiple = field.kind == McpFormFieldKind.multiSelect;
        final ids = value is List ? value : const <Object?>[];
        return Column(
          spacing: 6,
          children: [
            for (final option in field.options ?? const <QuestionOption>[])
              OptionTile(
                option,
                multiple: multiple,
                selected: multiple ? ids.contains(option.id) : value == option.id,
                onTap: onChanged == null
                    ? null
                    : () => onChanged(
                        !multiple
                            ? (value == option.id ? null : option.id)
                            : ids.contains(option.id)
                            ? [...ids.where((id) => id != option.id)]
                            : [...ids, option.id],
                      ),
              ),
          ],
        );
    }
  }
}

/// 一个选项，占满一行。
class OptionTile extends StatelessWidget {
  const OptionTile(
    this.option, {
    super.key,
    this.badge,
    this.fill,
    required this.multiple,
    required this.selected,
    required this.onTap,
  });

  final QuestionOption option;

  /// 名称后面的标记。
  final String? badge;

  /// 见 [OptionFrame.fill]。
  final Color? fill;
  final bool multiple;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: !multiple,
      child: OptionFrame(
        selected: selected,
        fill: fill,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                spacing: 10,
                children: [
                  OptionIcon(multiple: multiple, selected: selected),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            text: option.label,
                            children: [
                              if (badge != null)
                                TextSpan(
                                  text: '  $badge',
                                  style: context.sizes.meta(colors.textSecondary, weight: FontWeight.w500),
                                ),
                            ],
                          ),
                          style: context.sizes.ui(colors.textPrimary),
                        ),
                        if (option.description case final description?)
                          Text(description, style: context.sizes.meta(colors.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 选项的底，选中时变色。
class OptionFrame extends StatelessWidget {
  const OptionFrame({super.key, required this.selected, this.fill, required this.child});

  final bool selected;

  /// 默认是 `surface.field`，放在灰底上时要换。
  final Color? fill;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fill = this.fill ?? colors.field;
    return Material(
      color: selected ? Color.alphaBlend(colors.selected, fill) : fill,
      clipBehavior: Clip.antiAlias,
      borderRadius: TenonRadius.md,
      child: child,
    );
  }
}

class OptionIcon extends StatelessWidget {
  const OptionIcon({super.key, required this.multiple, required this.selected});

  final bool multiple;
  final bool selected;

  @override
  Widget build(BuildContext context) => LineIcon(
    switch ((multiple, selected)) {
      (true, true) => LineIcons.checkSquare,
      (true, false) => LineIcons.square,
      (false, true) => LineIcons.radioButton,
      (false, false) => LineIcons.circle,
    },
    size: 20,
    selected: selected,
    color: selected ? context.colors.link : context.colors.textTertiary,
  );
}

class _Input extends StatelessWidget {
  const _Input({
    required this.initial,
    this.label,
    this.hint,
    required this.secret,
    this.number = false,
    required this.readOnly,
    required this.onChanged,
  });

  final String initial;

  /// 只给读屏用，画面上另有标题。
  final String? label;
  final String? hint;
  final bool secret;
  final bool number;
  final bool readOnly;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: label,
      child: TextFormField(
        initialValue: initial,
        onChanged: onChanged,
        readOnly: readOnly,
        // 密文不显示，也不进输入法的联想和词库。
        obscureText: secret,
        enableSuggestions: !secret,
        autocorrect: !secret,
        minLines: 1,
        maxLines: secret || number ? 1 : 5,
        keyboardType: number ? const TextInputType.numberWithOptions(signed: true, decimal: true) : null,
        style: context.sizes.input(context.sizes.ui(colors.textPrimary)),
        decoration: colors.inputDecoration(hint: hint),
      ),
    );
  }
}
