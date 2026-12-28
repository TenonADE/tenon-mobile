import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../l10n/strings.dart';
import '../state/computers.dart';
import '../state/needs_you.dart';
import '../state/tasks.dart';
import 'glass.dart';
import 'needs_you_page.dart';
import 'sessions_page.dart';
import 'settings_page.dart';
import 'theme.dart';

/// 底部三个页签。切换时各页都留着，滚动位置和展开的内容不变。
class HomePage extends StatefulWidget {
  const HomePage(this.computers, {super.key});

  final Computers computers;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;

  /// 每页各用一个，否则在 iOS 上点状态栏会让三页一起回到顶部。
  final _scrolls = [ScrollController(), ScrollController(), ScrollController()];

  /// 下一次重新归类：每分钟一次，让相对时间和“今天”跟着走，有提醒先到期就提前。电脑不通知提醒到期。
  Timer? _clock;

  /// App 在后台时计时会停，回来后立即重新归类。
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onShow: _refresh);
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    _clock?.cancel();
    _lifecycle.dispose();
    for (final scroll in _scrolls) {
      scroll.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final tasks = Tasks(widget.computers.all);
    const minute = Duration(minutes: 1);
    final reminder = tasks.nextReminder?.difference(tasks.now) ?? minute;
    _clock?.cancel();
    _clock = Timer(reminder < minute ? reminder : minute, _refresh);
    final entries = needsYou(tasks);
    final pages = [
      SessionsPage(widget.computers, tasks, needs: entries.length, onNeeds: () => setState(() => _tab = 1)),
      NeedsYouPage(widget.computers, entries),
      SettingsPage(widget.computers),
    ];
    return Scaffold(
      // 内容从悬浮的底栏下面穿过，各页自己在末尾留空。
      extendBody: true,
      body: IndexedStack(
        index: _tab,
        children: [
          for (final (index, page) in pages.indexed)
            TickerMode(
              enabled: index == _tab,
              child: PrimaryScrollController(controller: _scrolls[index], child: page),
            ),
        ],
      ),
      bottomNavigationBar: TabDock(
        selected: _tab,
        onSelected: (index) => setState(() => _tab = index),
        tabs: [
          (
            icon: PhosphorIcons.listChecks,
            on: PhosphorIcons.listChecksFill,
            label: strings.tasks,
            // Domo 自己的只标在这一页里，不在“需要你”里。
            badge: tasks.agents.where((agent) => agent.waitingCount > 0 || agent.failureUnseen).length,
          ),
          (icon: PhosphorIcons.bell, on: PhosphorIcons.bellFill, label: strings.needsYou, badge: entries.length),
          (icon: PhosphorIcons.gearSix, on: PhosphorIcons.gearSixFill, label: strings.settings, badge: 0),
        ],
      ),
    );
  }
}

typedef DockTab = ({IconData icon, IconData on, String label, int badge});

/// 悬浮在内容上面的胶囊底栏。
class TabDock extends StatelessWidget {
  const TabDock({required this.tabs, required this.selected, required this.onSelected, super.key});

  final List<DockTab> tabs;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    // iPhone 底部的横条很窄，底栏可以压进它的安全区；Android 的三个按键不能压。
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, inset > 40 ? inset + 8 : 22),
      child: Glass(
        shadows: context.colors.shadow2,
        child: Container(
          height: 60,
          padding: const EdgeInsets.all(4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final (index, tab) in tabs.indexed) Expanded(child: _tab(context, index, tab))],
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, int index, DockTab tab) {
    final colors = context.colors;
    final on = index == selected;
    final color = on ? colors.link : colors.textSecondary;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Builder(
        builder: (context) => Semantics(
          button: true,
          selected: on,
          child: Material(
            color: on ? colors.selected : Colors.transparent,
            borderRadius: TenonRadius.full,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onSelected(index),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(on ? tab.on : tab.icon, size: context.sizes.iconNav, color: color),
                      Text(
                        tab.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.sizes.micro(color, weight: FontWeight.w600),
                      ),
                    ],
                  ),
                  if (tab.badge > 0)
                    Align(
                      alignment: Alignment.topCenter,
                      child: Transform.translate(offset: const Offset(13, 2), child: _badge(context, tab.badge)),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _badge(BuildContext context, int count) => Container(
    height: 18,
    constraints: const BoxConstraints(minWidth: 18),
    padding: const EdgeInsets.symmetric(horizontal: 5),
    decoration: BoxDecoration(color: context.colors.waitingDot, borderRadius: TenonRadius.full),
    child: Center(
      widthFactor: 1,
      child: Text(
        '$count',
        textScaler: TextScaler.noScaling,
        style: context.sizes.micro(_onBadge, weight: FontWeight.w700).copyWith(height: 1),
      ),
    ),
  );

  /// 橙色底上的深字，深浅色相同。
  static const _onBadge = Color(0xff1b1206);
}
