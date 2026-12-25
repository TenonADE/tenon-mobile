import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../l10n/strings.dart';
import '../state/computers.dart';
import '../state/needs_you.dart';
import '../state/tasks.dart';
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
    final colors = context.colors;
    final tasks = Tasks(widget.computers.all);
    const minute = Duration(minutes: 1);
    final reminder = tasks.nextReminder?.difference(tasks.now) ?? minute;
    _clock?.cancel();
    _clock = Timer(reminder < minute ? reminder : minute, _refresh);
    final entries = needsYou(tasks);
    final pages = [
      SessionsPage(
        widget.computers,
        tasks,
        needs: countNeeds(entries.where((entry) => !entry.agent)),
        onNeeds: () => setState(() => _tab = 1),
      ),
      NeedsYouPage(widget.computers, entries),
      SettingsPage(widget.computers),
    ];
    Widget mark(IconData icon, int badge) => Badge.count(
      count: badge,
      isLabelVisible: badge > 0,
      backgroundColor: colors.waiting,
      textColor: colors.app,
      child: Icon(icon),
    );
    NavigationDestination tab(IconData icon, IconData selected, String label, {int badge = 0}) =>
        NavigationDestination(icon: mark(icon, badge), selectedIcon: mark(selected, badge), label: label);
    return Scaffold(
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
      bottomNavigationBar: DecoratedBox(
        // 画在前面，否则被页签的底色盖住。
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.borderSubtle)),
        ),
        child: NavigationBarTheme(
          data: NavigationBarThemeData(
            iconTheme: WidgetStateProperty.resolveWith(
              (states) => IconThemeData(size: 22, color: _tint(colors, states)),
            ),
            labelTextStyle: WidgetStateProperty.resolveWith(
              (states) => context.sizes.micro(_tint(colors, states), weight: FontWeight.w500),
            ),
          ),
          child: NavigationBar(
            height: 60,
            backgroundColor: colors.app,
            indicatorColor: Colors.transparent,
            selectedIndex: _tab,
            onDestinationSelected: (index) => setState(() => _tab = index),
            destinations: [
              tab(PhosphorIcons.listChecks, PhosphorIcons.listChecksFill, strings.tasks),
              tab(PhosphorIcons.bell, PhosphorIcons.bellFill, strings.needsYou, badge: countNeeds(entries)),
              tab(PhosphorIcons.gearSix, PhosphorIcons.gearSixFill, strings.settings),
            ],
          ),
        ),
      ),
    );
  }

  static Color _tint(TenonColors colors, Set<WidgetState> states) =>
      states.contains(WidgetState.selected) ? colors.link : colors.textTertiary;
}
