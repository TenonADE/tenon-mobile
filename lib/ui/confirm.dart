import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import 'app_shell.dart';
import 'pair_page.dart';
import 'theme.dart';

/// 两个按钮并排的确认框，左边默认是“取消”。点右边为 true，点左边为 false，点外面或返回为 null。
///
/// [danger] 是移除这类不能撤销的。
Future<bool?> showConfirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  String? decline,
  bool danger = false,
}) => showDialog<bool>(
  context: context,
  builder: (context) {
    final colors = context.colors;
    const padding = EdgeInsets.symmetric(horizontal: 12);
    return Dialog(
      insetPadding: const EdgeInsets.all(32),
      constraints: const BoxConstraints(maxWidth: 320),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(body, style: context.sizes.meta(colors.textSecondary).copyWith(height: 1.55)),
            const SizedBox(height: 14),
            Row(
              spacing: 10,
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, false),
                    style: FilledButton.styleFrom(
                      padding: padding,
                      backgroundColor: colors.field,
                      foregroundColor: colors.textPrimary,
                    ),
                    child: Text(decline ?? MaterialLocalizations.of(context).cancelButtonLabel),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: FilledButton.styleFrom(
                      padding: padding,
                      backgroundColor: danger ? colors.errorSolid : null,
                      foregroundColor: danger ? Colors.white : null,
                    ),
                    child: Text(action),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  },
);

/// 配对失效的电脑：重新配对，或者移除。
Future<void> resolveUnpaired(BuildContext context, Computers computers, Computer computer) async {
  final strings = Strings.of(context);
  final again = await showConfirm(
    context,
    title: strings.unpairedTitle(computer.host.name),
    body: strings.unpairedBody,
    decline: strings.remove,
    action: strings.pairAgain,
  );
  if (!context.mounted || again == null) return;
  if (again) {
    AppShell.open(context, PairPage(computers));
  } else {
    await _removeFromChats(context, computers, computer);
  }
}

/// 确认后移除配对失效的电脑。
Future<void> removeUnpaired(BuildContext context, Computers computers, Computer computer) async {
  final strings = Strings.of(context);
  final confirmed = await showConfirm(
    context,
    title: strings.removeTitle(computer.host.name),
    body: strings.removeUnpairedBody,
    action: strings.remove,
    danger: true,
  );
  if (context.mounted && confirmed == true) await _removeFromChats(context, computers, computer);
}

/// 先回到首页，不留着这台电脑的对话。
Future<void> _removeFromChats(BuildContext context, Computers computers, Computer computer) {
  AppShell.of(context).navigator.popUntil((route) => route.isFirst);
  return computers.remove(computer);
}
