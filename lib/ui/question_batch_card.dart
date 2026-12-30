import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/batch_draft.dart';
import '../state/conversation.dart';
import 'question_card.dart';
import 'request_rows.dart';
import 'theme.dart';

/// 提问卡：Agent 一次提的几个问题。等待时可以逐题选，处理后只留问题和回答。
class QuestionBatchCard extends StatelessWidget {
  const QuestionBatchCard(this.item, {super.key});

  final QuestionBatchItem item;

  @override
  Widget build(BuildContext context) {
    if (item.status != QuestionBatchItemStatus.pending) return _Settled(item);
    final RequestScope(:conversation, :online) = RequestScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([conversation, conversation.batch, conversation.replyTo(item.id)]),
      builder: (context, _) => _waiting(context, conversation, online),
    );
  }

  Widget _waiting(BuildContext context, Conversation conversation, bool online) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Conversation(:supportsBatch, :uploads) = conversation;
    final reply = conversation.replyTo(item.id);
    final batchLocked = conversation.batchLocked || reply.busy;
    final questions = item.questions;
    final draft = switch (conversation.batch.value) {
      final draft? when draft.itemId == item.id => draft,
      _ => BatchDraft.empty(item),
    };
    final left = questions.length - draft.answered;
    // 输入框里的照片和文件一起发出，要等它们传完。
    final switching = conversation.handoff.runtime != null;
    final otherChat = switching && !conversation.inPlace;
    final canSend = online && !batchLocked && uploads.ready && !otherChat && conversation.switchReady;
    final note = reply.interrupted
        ? strings.submitInterrupted
        : reply.failure != null
        ? strings.submitFailed('${reply.failure}')
        : !online
        ? strings.submitOffline
        : !supportsBatch
        ? strings.batchUpgrade
        : batchLocked
        ? strings.submitting
        : otherChat
        ? strings.handoffBatch
        : switching && !conversation.switchReady
        ? strings.domoBusy
        : !uploads.ready
        ? strings.attachPending
        : left > 0 && draft.answered > 0
        ? strings.batchLeft(left)
        : null;
    return WaitingCard(
      content: item,
      title: strings.batchWaiting(questions.length),
      skipId: supportsBatch && !conversation.batchLocked ? item.id : null,
      children: [
        for (final (index, question) in questions.indexed)
          _Question(
            question,
            number: index + 1,
            pick: draft.picks[index],
            onChanged: supportsBatch && !batchLocked ? (change) => conversation.pick(item, index, change) : null,
          ),
        if (note != null)
          Semantics(liveRegion: true, child: Text(note, style: context.sizes.meta(colors.textSecondary))),
        if (supportsBatch)
          ActionButtons([
            ActionButton(
              left > 0 && draft.answered > 0 ? strings.batchSend(draft.answered) : strings.send,
              primary: true,
              onPressed: canSend && draft.answered > 0 ? () => conversation.sendBatch(item) : null,
            ),
            if (left > 0)
              ActionButton(
                draft.answered > 0 ? strings.batchRest : strings.batchAll,
                onPressed: canSend ? () => conversation.sendBatch(item, recommended: true) : null,
              ),
          ]),
      ],
    );
  }
}

/// 一个问题和它的选项，最后固定一项自己输入。[onChanged] 为 null 时不能改。
class _Question extends StatelessWidget {
  const _Question(this.question, {required this.number, required this.pick, required this.onChanged});

  final BatchQuestion question;
  final int number;
  final BatchPick pick;
  final void Function(BatchPick Function(BatchPick pick) change)? onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final BatchPick(:choice, :text) = pick;
    final onChanged = this.onChanged;
    // 已选中的再点一次取消。
    VoidCallback? toggle(int option) => onChanged == null
        ? null
        : () => onChanged((pick) => BatchPick(choice: pick.choice == option ? null : option, text: pick.text));
    final own = choice == BatchPick.own;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text('$number. ${question.question}', style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w500)),
          for (final (index, BatchOption(:label, :description)) in question.options.indexed)
            OptionTile(
              QuestionOption(id: '$index', label: label, description: description),
              badge: index == 0 ? strings.batchRecommended : null,
              multiple: false,
              selected: choice == index,
              onTap: toggle(index),
            ),
          OptionFrame(
            selected: own,
            child: Row(
              children: [
                Semantics(
                  checked: own,
                  inMutuallyExclusiveGroup: true,
                  label: strings.batchOwn,
                  child: InkWell(
                    onTap: toggle(BatchPick.own),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
                      child: OptionIcon(multiple: false, selected: own),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 4, 4, 4),
                    child: Semantics(
                      label: strings.batchOwnOf(question.question),
                      child: TextFormField(
                        initialValue: text,
                        readOnly: onChanged == null,
                        onTap: () => onChanged?.call((pick) => BatchPick(choice: BatchPick.own, text: pick.text)),
                        onChanged: (text) => onChanged?.call((_) => BatchPick(choice: BatchPick.own, text: text)),
                        inputFormatters: [_limit],
                        minLines: 1,
                        maxLines: 5,
                        style: context.sizes.input(context.sizes.ui(colors.textPrimary)),
                        decoration: colors
                            .inputDecoration(hint: strings.batchOwn, radius: TenonRadius.sm)
                            .copyWith(
                              hintStyle: TextStyle(color: colors.textBody),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Settled extends StatelessWidget {
  const _Settled(this.item);

  final QuestionBatchItem item;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final QuestionBatchItem(:questions, :results) = item;
    final label = context.sizes.meta(colors.textSecondary);
    if (results == null) {
      return AnsweredRow(
        item.id,
        title: strings.batchSkipped(questions.length),
        answer: questions.map((q) => q.title).join(' · '),
        skipped: true,
        children: [for (final BatchQuestion(:question) in questions) Text(question, style: label)],
      );
    }
    final answers = [
      for (final (index, BatchResult(:option, :text)) in results.indexed)
        option == null ? text : questions[index].options[option].label,
    ];
    final answered = answers.nonNulls.length;
    return AnsweredRow(
      item.id,
      title: answered < questions.length
          ? strings.batchPartial(answered, questions.length - answered)
          : strings.questionAnswered,
      answer: answers.nonNulls.join(' · '),
      children: [
        for (final (index, BatchQuestion(:question)) in questions.indexed)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(question, style: label),
              Text(
                answers[index] ?? strings.batchSkip,
                style: context.sizes.ui(answers[index] == null ? colors.textTertiary : colors.textPrimary),
              ),
            ],
          ),
      ],
    );
  }
}

/// 协议按码点限制回答的长度，一个表情可能有好几个码点。超过时电脑会断开连接。
final _limit = TextInputFormatter.withFunction((_, next) {
  if (next.text.runes.length <= 2000) return next;
  final text = String.fromCharCodes(next.text.runes.take(2000));
  return TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );
});
