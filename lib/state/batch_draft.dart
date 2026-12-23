import 'package:tenon_protocol/tenon_protocol.dart';

/// 提问卡里一题的填写。选中的和自己写的分开记，换选项后写过的话还在。
class BatchPick {
  const BatchPick({this.choice, this.text = ''});

  /// 表示选了“自己输入”的 [choice]。
  static const own = -1;

  /// 选项下标，为 null 是没选。
  final int? choice;
  final String text;

  /// 自己输入但没写内容算没答。
  BatchResult get result => switch (choice) {
    own when text.trim().isEmpty => const BatchResult(),
    own => BatchResult(text: text.trim()),
    _ => BatchResult(option: choice),
  };

  bool get answered => isAnswered(result);
}

/// 一张提问卡填到一半的回答，[picks] 与问题逐项对应，随下一条消息一起发出。
class BatchDraft {
  const BatchDraft(this.itemId, this.picks);

  BatchDraft.empty(QuestionBatchItem item) : this(item.id, List.filled(item.questions.length, const BatchPick()));

  /// 把交上去的回答填回来。
  BatchDraft.of(String itemId, List<BatchResult> results)
    : this(itemId, [
        for (final BatchResult(:option, :text) in results)
          text == null ? BatchPick(choice: option) : BatchPick(choice: BatchPick.own, text: text),
      ]);

  final String itemId;
  final List<BatchPick> picks;

  int get answered => picks.where((pick) => pick.answered).length;

  BatchDraft put(int index, BatchPick pick) => BatchDraft(itemId, [...picks]..[index] = pick);

  /// 没答的题都选第一项，也就是推荐。写过的话留着。
  BatchDraft recommended() =>
      BatchDraft(itemId, [for (final pick in picks) pick.answered ? pick : BatchPick(choice: 0, text: pick.text)]);

  QuestionBatchAnswers get answers =>
      QuestionBatchAnswers(itemId: itemId, results: [for (final pick in picks) pick.result]);
}

bool isAnswered(BatchResult result) => result.option != null || result.text != null;
