import 'package:material_ui/material_ui.dart';

import '../state/computers.dart';
import 'home_page.dart';

/// 首页和从它打开的各页，放在自己的 [Navigator] 里。确认框和整窗页面在外层，会盖住它们。
class AppShell extends StatefulWidget {
  const AppShell(this.computers, {super.key});

  final Computers computers;

  static NavigatorState of(BuildContext context) =>
      context.findAncestorStateOfType<_AppShellState>()!._navigator.currentState!;

  static void open(BuildContext context, Widget page) => of(context).push(ShellRoute(builder: (_) => page));

  /// 外层有东西盖着。这时里面最上面一页的 `isCurrent` 仍为 true。
  static bool coveredOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Cover>()!.covered;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _navigator = GlobalKey<NavigatorState>();

  /// 只建一次，换新的会让里面的页面全部重建。
  late final _pages = Navigator(
    key: _navigator,
    onGenerateRoute: (_) => MaterialPageRoute<void>(
      builder: (_) => ListenableBuilder(listenable: widget.computers, builder: (_, _) => HomePage(widget.computers)),
    ),
  );

  @override
  Widget build(BuildContext context) => _Cover(
    covered: !ModalRoute.isCurrentOf(context)!,
    // 系统的返回只问外层，要转给里面。
    child: NavigatorPopHandler<void>(onPopWithResult: (_) => _navigator.currentState!.maybePop(), child: _pages),
  );
}

class _Cover extends InheritedWidget {
  const _Cover({required this.covered, required super.child});

  final bool covered;

  @override
  bool updateShouldNotify(_Cover old) => old.covered != covered;
}

/// 外壳里的一页。
class ShellRoute extends MaterialPageRoute<void> {
  ShellRoute({required super.builder});

  /// 外层盖着确认框时，Android 的返回手势归确认框，不能退掉下面这一页。
  @override
  bool get popGestureEnabled =>
      super.popGestureEnabled && !navigator!.context.getInheritedWidgetOfExactType<_Cover>()!.covered;
}
