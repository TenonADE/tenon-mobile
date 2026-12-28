import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/needs_you.dart';
import 'app_shell.dart';
import 'line_icon.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 平板横屏最左边的图标栏：新建、对话、用量，设置在最下面。
class Rail extends StatelessWidget {
  const Rail(this.shell, {required this.badge, super.key});

  static const width = 52.0;

  final AppShellState shell;

  /// 对话列表没显示，要在“对话”上标出需要你的件数。
  final bool badge;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final computers = shell.widget.computers;
    return SafeArea(
      right: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: SpaceTokens.space4),
        child: ListenableBuilder(
          listenable: computers,
          builder: (context, _) {
            final tasks = computers.tasks();
            // Domo 自己的请求不列进“需要你”，这里一起算。
            final needs = badge ? needsYou(tasks).length + tasks.agents.where((task) => task.needsUser).length : 0;
            Widget entry(ShellPart part, LineIconData icon, String label) {
              final on = shell.part == part;
              return IconButton(
                onPressed: () => shell.go(part),
                tooltip: label,
                isSelected: on,
                icon: LineIcon(icon, size: context.sizes.iconToolbar, selected: on),
                style: _style(on ? colors.textPrimary : colors.textSecondary, on ? colors['wall.selected'] : null),
              );
            }

            return Column(
              spacing: SpaceTokens.space4,
              children: [
                IconButton(
                  onPressed: shell.startNew,
                  tooltip: strings.newTask,
                  icon: LineIcon(LineIcons.notePencil, size: context.sizes.iconToolbar),
                  style: _style(colors.accentText, colors.accent),
                ),
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    entry(ShellPart.chats, LineIcons.chats, strings.tasks),
                    if (needs > 0) Positioned(top: 0, right: 0, child: IgnorePointer(child: _Badge(needs))),
                  ],
                ),
                entry(ShellPart.usage, LineIcons.chartBar, strings.usageStatistics),
                const Spacer(),
                entry(ShellPart.settings, LineIcons.gearSix, strings.settings),
              ],
            );
          },
        ),
      ),
    );
  }

  static ButtonStyle _style(Color color, Color? background) => IconButton.styleFrom(
    fixedSize: const Size.square(44),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: const RoundedRectangleBorder(borderRadius: TenonRadius.md),
    foregroundColor: color,
    backgroundColor: background,
  );
}

class _Badge extends StatelessWidget {
  const _Badge(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: Strings.of(context).needsCount(count),
      excludeSemantics: true,
      child: Container(
        height: 16,
        constraints: const BoxConstraints(minWidth: 16),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(borderRadius: TenonRadius.full, color: colors.waiting),
        child: Text(
          count > 99 ? '99+' : '$count',
          textScaler: TextScaler.noScaling,
          style: context.sizes.micro(colors.sidebar, weight: FontWeight.w600),
        ),
      ),
    );
  }
}
