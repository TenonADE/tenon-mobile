import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'card.dart';
import 'section.dart';
import 'theme.dart';

/// 网页版在手机和平板上配对前，先引导添加到主屏幕。
class InstallPage extends StatelessWidget {
  const InstallPage({required this.onSkip, this.invited = false, super.key});

  final VoidCallback onSkip;
  final bool invited;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final body = context.sizes.meta(colors.textSecondary);
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    final steps = [
      if (ios) ...[
        strings.installIosOpen,
        strings.installIosShare,
        strings.installIosAdd,
      ] else ...[
        strings.installAndroidMenu,
        strings.installAndroidAdd,
      ],
      strings.installOpen,
    ];
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
              children: [
                PageTitle(strings.installTitle),
                if (invited) ...[
                  const SizedBox(height: 12),
                  FilledButton(onPressed: onSkip, child: Text(strings.pairBrowserInvite)),
                ],
                const SizedBox(height: 10),
                Text(ios ? strings.installWhyIos : strings.installWhyAndroid, style: body),
                const SizedBox(height: 16),
                PageCard(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      spacing: 12,
                      children: [
                        for (final (index, step) in steps.indexed)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 10,
                            children: [
                              Text('${index + 1}', style: context.sizes.ui(colors.link, weight: FontWeight.w600)),
                              Expanded(child: Text(step, style: context.sizes.ui(colors.textPrimary))),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (!invited)
                  TextButton(
                    onPressed: onSkip,
                    style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                    child: Text(strings.installSkip),
                  ),
                if (ios)
                  Text(
                    strings.installSkipIos,
                    style: context.sizes.meta(colors.textTertiary),
                    textAlign: TextAlign.center,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
