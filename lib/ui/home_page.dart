import 'package:material_ui/material_ui.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import 'action_sheet.dart';
import 'app_shell.dart';
import 'artifacts_page.dart';
import 'pair_page.dart';
import 'confirm.dart';
import 'connection_notice.dart';
import 'line_icon.dart';
import 'new_task_page.dart';
import 'place_icon.dart';
import 'section.dart';
import 'session_list_page.dart';
import 'sessions_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'usage_page.dart';
import 'wall.dart';

/// 首页：侧栏铺满屏幕，顶上是选电脑、搜索、用量和设置，新建是悬浮按钮。
///
/// 平板横屏时是左边的侧栏，背景由外壳给出，用量、设置和新建在图标栏里。
class HomePage extends StatelessWidget {
  const HomePage(this.computers, {super.key});

  final Computers computers;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: computers, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final split = AppShell.splitOf(context);
    Widget entry(LineIconData icon, String label, Widget Function() page) => IconButton(
      onPressed: () => AppShell.open(context, page()),
      tooltip: label,
      icon: LineIcon(icon, size: context.sizes.iconToolbar),
      style: IconButton.styleFrom(fixedSize: const Size.square(44), foregroundColor: colors.textSecondary),
    );
    final pluginPages = [
      if (!split && computers.shown.any((c) => c.artifactsEnabled))
        SheetItem(
          strings.artifacts,
          icon: LineIcons.cube,
          onTap: () => AppShell.open(context, ArtifactsPage(computers)),
        ),
    ];
    final list = PageArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 3, 0),
            child: Row(
              children: [
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: _ComputerPicker(computers)),
                ),
                entry(LineIcons.magnifyingGlass, strings.search, () => SessionListPage(computers)),
                if (!split) ...[
                  entry(LineIcons.chartBar, strings.usageStatistics, () => UsagePage(computers)),
                  if (pluginPages.isNotEmpty)
                    IconButton(
                      onPressed: () => showActionSheet(context, strings.pluginPages, pluginPages),
                      tooltip: strings.pluginPages,
                      icon: LineIcon(
                        LineIcons.puzzlePiece,
                        size: context.sizes.iconToolbar,
                        color: colors.textSecondary,
                      ),
                    ),
                  entry(LineIcons.gearSix, strings.settings, () => SettingsPage(computers)),
                ],
              ],
            ),
          ),
          // 单列和分栏来回切换时搬过去，滚动和展开的位置不变。
          Expanded(child: SessionsPage(computers, key: GlobalObjectKey(computers))),
        ],
      ),
    );
    if (split) return list;
    return Scaffold(
      body: Wall(home: true, child: list),
      // 位置由 Scaffold 定，避开系统手势条和底部的提示。
      floatingActionButton: DecoratedBox(
        decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: colors.shadow2),
        child: IconButton(
          onPressed: () => AppShell.open(context, NewTaskPage(computers)),
          tooltip: strings.newTask,
          icon: const LineIcon(LineIcons.notePencil, size: 24),
          style: IconButton.styleFrom(
            fixedSize: const Size.square(56),
            foregroundColor: Colors.white,
            backgroundColor: colors.vivid,
          ),
        ),
      ),
    );
  }
}

/// 选界面里显示哪台电脑的胶囊，看上去高 34，点击范围 44。没显示的电脑有事要处理时有小点。
class _ComputerPicker extends StatelessWidget {
  const _ComputerPicker(this.computers);

  final Computers computers;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final picked = computers.picked;
    final size = context.sizes.icon;
    late final tasks = computers.tasks();
    final waiting = picked != null && computers.all.any((item) => item != picked && tasks.needsOn(item) > 0);
    return Semantics(
      button: true,
      label: strings.computersToShow,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _choose(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Container(
            constraints: const BoxConstraints(minHeight: 34),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(borderRadius: TenonRadius.full, color: colors['wall.field']),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                if (picked == null)
                  LineIcon(LineIcons.devices, size: size, color: colors.textSecondary)
                else
                  PlaceIcon.computer(picked, size: size),
                Flexible(
                  child: Text(
                    picked?.host.name ?? strings.allComputers,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w500),
                  ),
                ),
                if (waiting) Semantics(label: strings.hiddenNeeds, child: Dot(colors.waitingDot)),
                LineIcon(LineIcons.caretDown, size: 16, color: colors.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _choose(BuildContext context) {
    final strings = Strings.of(context);
    final picked = computers.picked;
    showActionSheet(context, strings.computersToShow, [
      SheetItem(
        strings.allComputers,
        icon: LineIcons.devices,
        checked: picked == null,
        onTap: () => computers.view.computer = null,
      ),
      for (final computer in computers.all)
        SheetItem(
          computer.host.name,
          leading: PlaceIcon.computer(computer, size: context.sizes.iconToolbar),
          trailing: _ComputerState(computers, computer),
          checked: computer == picked,
          onTap: () => computer.status == ConnectionStatus.untrusted
              ? resolveUnpaired(context, computers, computer)
              : computers.view.computer = computer.host.id,
        ),
      SheetItem(
        strings.addComputer,
        icon: LineIcons.plus,
        divided: true,
        onTap: () => AppShell.open(context, PairPage(computers)),
      ),
    ]);
  }
}

/// 菜单里一台电脑的连接状态，没显示的还写有几件要处理。菜单开着时随连接更新。
class _ComputerState extends StatelessWidget {
  const _ComputerState(this.computers, this.computer);

  final Computers computers;
  final Computer computer;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: computers,
    builder: (context, _) {
      final strings = Strings.of(context);
      final colors = context.colors;
      final needs = computers.shown.contains(computer) ? 0 : computers.tasks().needsOn(computer);
      return Wrap(
        spacing: 8,
        children: [
          if (needs > 0)
            Text(strings.needsCount(needs), style: context.sizes.meta(colors.waiting, weight: FontWeight.w600)),
          Text(
            computerConnectionState(strings, computer),
            style: context.sizes.meta(computer.blocked ? colors.error : colors.textTertiary),
          ),
        ],
      );
    },
  );
}
