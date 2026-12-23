import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/batch_draft.dart';
import '../state/conversation.dart';
import 'question_card.dart';
import 'request_rows.dart';
import 'theme.dart';

/// 提问卡：助手一次提的几个问题。等待时可以逐题选，处理后只留问题和回答。
class QuestionBatchCard extends StatelessWidget {
  const QuestionBatchCard(this.item, {super.key});

  final QuestionBatchItem item;

  @override
  Widget build(BuildContext context) {
    if (item.status != QuestionBatchItemStatus.pending) return _Settled(item);
    final RequestScope(:conversation, :online) = RequestScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([conversation, conversation.batch]),
      builder: (context, _) => _waiting(context, conversation, online),
    );
  }

  Widget _waiting(BuildContext context, Conversation conversation, bool online) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Conversation(:supportsBatch, :batchLocked, :sending) = conversation;
    final questions = item.questions;
    final draft = switch (conversation.batch.value) {
      final draft? when draft.itemId == item.id => draft,
      _ => BatchDraft.empty(item),
    };
    final left = questions.length - draft.answered;
    final canSend = online && !batchLocked;
    final note = !supportsBatch
        ? strings.batchUpgrade
        : !online
        ? strings.submitOffline
        : batchLocked
        ? strings.submitting
        : left > 0 && draft.answered > 0
        ? strings.batchLeft(left)
        : null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: colors.waitingSurface, borderRadius: TenonRadius.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            strings.batchWaiting(questions.length),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: colors.waiting),
          ),
          for (final (index, question) in questions.indexed)
            _Question(
              question,
              number: index + 1,
              pick: draft.picks[index],
              onChanged: supportsBatch && !batchLocked ? (change) => conversation.pick(item, index, change) : null,
            ),
          if (note != null)
            Semantics(
              liveRegion: true,
              child: Text(note, style: TextStyle(fontSize: 12.5, height: 1.4, color: colors.textSecondary)),
            ),
          if (supportsBatch) ...[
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
          ],
        ],
      ),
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
          Text(
            '$number. ${question.question}',
            style: TextStyle(fontSize: 14.5, height: 1.4, fontWeight: FontWeight.w500, color: colors.textPrimary),
          ),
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
                  child: Semantics(
                    label: strings.batchOwnOf(question.question),
                    child: TextFormField(
                      initialValue: text,
                      readOnly: onChanged == null,
                      onTap: () => onChanged?.call((pick) => BatchPick(choice: BatchPick.own, text: pick.text)),
                      onChanged: (text) => onChanged?.call((_) => BatchPick(choice: BatchPick.own, text: text)),
                      inputFormatters: [LengthLimitingTextInputFormatter(2000)],
                      minLines: 1,
                      maxLines: 5,
                      style: TextStyle(fontSize: 14, height: 1.4, color: colors.textPrimary),
                      decoration: InputDecoration(
                        hintText: strings.batchOwn,
                        hintStyle: TextStyle(color: colors.textTertiary),
                        isDense: true,
                        contentPadding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
                        border: InputBorder.none,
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
    final answered = results?.where(isAnswered).length ?? 0;
    final skipped = questions.length - answered;
    final label = TextStyle(fontSize: 12.5, height: 1.4, color: colors.textSecondary);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: TenonRadius.xxl,
        border: Border.all(color: colors.borderDefault),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Row(
            spacing: 8,
            children: [
              Icon(results == null ? Icons.skip_next : Icons.check, size: 15, color: colors.textTertiary),
              Expanded(
                child: Text(
                  results == null
                      ? strings.batchSkipped(skipped)
                      : skipped > 0
                      ? strings.batchPartial(answered, skipped)
                      : strings.questionAnswered,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: colors.textPrimary),
                ),
              ),
            ],
          ),
          for (final (index, BatchQuestion(:question, :title, :options)) in questions.indexed)
            Padding(
              padding: const EdgeInsets.only(left: 23),
              child: results == null
                  ? Text(question, style: label)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: label),
                        _answer(strings, colors, options, results[index]),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  static Text _answer(Strings strings, TenonColors colors, List<BatchOption> options, BatchResult result) {
    final answer = switch (result.option) {
      null => result.text,
      final option => options[option].label,
    };
    return Text(
      answer ?? strings.batchSkip,
      style: TextStyle(fontSize: 14, height: 1.4, color: answer == null ? colors.textTertiary : colors.textPrimary),
    );
  }
}
