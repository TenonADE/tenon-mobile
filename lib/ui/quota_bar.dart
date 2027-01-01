import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import 'runtime_info.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 额度与上下文 3 档颜色：≤70% 跟随主题强调色，>70% 且 ≤95% 用偏黄色，>95% 用红色。
Color quotaColor(TenonColors colors, num ratio) {
  if (ratio > 0.95) return colors.error;
  if (ratio > 0.7) return colors.caution;
  return colors.normal;
}

/// 4px 高的圆角胶囊额度条，底色为 `surface.field`，填充色按 3 档阈值着色。
class QuotaBar extends StatelessWidget {
  const QuotaBar({required this.ratio, super.key, this.width});

  final num ratio;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fill = quotaColor(colors, ratio);
    final fraction = ratio.toDouble().clamp(0.0, 1.0);
    return SizedBox(
      width: width,
      height: SpaceTokens.space4,
      child: ClipRRect(
        borderRadius: TenonRadius.full,
        child: ColoredBox(
          color: colors.field,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: fraction,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(color: fill, borderRadius: TenonRadius.full),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 额度的时段，如“5 小时”“7 天”。没写时长时用“额度”。
String quotaSpan(Strings strings, QuotaWindow window) => switch (window.durationMinutes) {
  null => strings.runtimeQuota,
  final minutes when minutes % 1440 == 0 => strings.quotaDays(minutes ~/ 1440),
  final minutes => strings.quotaHours((minutes / 60).round()),
};

/// 一段额度的用量、恢复时间和查询时间。
class QuotaWindowRow extends StatelessWidget {
  const QuotaWindowRow(this.window, {super.key});

  final QuotaWindow window;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final ratio = window.usedRatio;
    final remainingText = switch (window.remaining) {
      null => null,
      final amount => strings.quotaRemaining(formatQuotaAmount(amount, window.unit)),
    };
    final updatedTime = formatQuotaTime(strings, window.updatedAt);
    final metaParts = [
      if (ratio != null && remainingText != null) remainingText,
      if (window.resetsAt case final resetsAt?) strings.quotaResetsAt(formatQuotaTime(strings, resetsAt)),
      window.source == QuotaWindowSource.query
          ? strings.quotaQueriedAt(updatedTime)
          : strings.quotaReportedAt(updatedTime),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpaceTokens.space8,
        children: [
          Row(
            spacing: SpaceTokens.space8,
            children: [
              Expanded(
                child: Text(window.label, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
              ),
              if (ratio != null)
                Text(
                  strings.quotaUsed((ratio * 100).round()),
                  style: context.sizes.meta(quotaColor(colors, ratio), weight: FontWeight.w600),
                )
              else if (remainingText != null)
                Text(remainingText, style: context.sizes.meta(colors.textSecondary)),
            ],
          ),
          if (ratio != null) QuotaBar(ratio: ratio),
          Text(metaParts.join(' · '), style: context.sizes.meta(colors.textTertiary)),
        ],
      ),
    );
  }
}
