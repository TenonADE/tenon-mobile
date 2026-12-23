import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../state/computers.dart';
import '../state/needs_you.dart';
import 'needs_you_page.dart';
import 'sessions_page.dart';
import 'settings_page.dart';
import 'theme.dart';

/// 底部三个页签。切换时各页都留着，滚动位置和筛选不变。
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

  @override
  void dispose() {
    for (final scroll in _scrolls) {
      scroll.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final entries = needsYou(widget.computers.all);
    final count = entries.fold(0, (sum, entry) => sum + entry.count);
    final pages = [
      SessionsPage(widget.computers),
      NeedsYouPage(widget.computers, entries),
      SettingsPage(widget.computers),
    ];
    NavigationDestination tab(IconData icon, String label, {int badge = 0}) => NavigationDestination(
      icon: Badge.count(
        count: badge,
        isLabelVisible: badge > 0,
        backgroundColor: colors.waiting,
        textColor: colors.app,
        child: Icon(icon),
      ),
      label: label,
    );
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: [
          for (final (index, page) in pages.indexed) PrimaryScrollController(controller: _scrolls[index], child: page),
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
              (states) => TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: _tint(colors, states)),
            ),
          ),
          child: NavigationBar(
            height: 60,
            backgroundColor: colors.app,
            indicatorColor: Colors.transparent,
            selectedIndex: _tab,
            onDestinationSelected: (index) => setState(() => _tab = index),
            destinations: [
              tab(Icons.checklist, strings.tasks),
              tab(Icons.notifications_none, strings.needsYou, badge: count),
              tab(Icons.settings_outlined, strings.settings),
            ],
          ),
        ),
      ),
    );
  }

  static Color _tint(TenonColors colors, Set<WidgetState> states) =>
      states.contains(WidgetState.selected) ? colors.accent : colors.textTertiary;
}
