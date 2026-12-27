import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import 'choose.dart';
import 'harness_mark.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 一个搭档：Agent 图标、名字、适合做什么和模型。
class PartnerRow extends StatelessWidget {
  const PartnerRow(this.partner, {super.key, required this.runtime, required this.onTap, this.trailing});

  final Partner partner;

  /// Agent 已经不在这台电脑上时为 null。
  final Runtime? runtime;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Partner(:name, :description, config: SessionConfig(:modelId)) = partner;
    final model = switch (runtime) {
      null => modelId,
      final runtime => modelOf(runtime, modelId) ?? defaultModel(strings, runtime),
    };
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: max(44, context.sizes.rowTall)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
          child: Row(
            spacing: SpaceTokens.space12,
            children: [
              HarnessMark(runtime?.harness, size: context.sizes.iconToolbar),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: SpaceTokens.space4,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                    ),
                    if (description != null)
                      Text(
                        description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.sizes.meta(colors.textSecondary),
                      ),
                    if (model != null)
                      Text(
                        model,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.sizes.meta(colors.textTertiary),
                      ),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}
