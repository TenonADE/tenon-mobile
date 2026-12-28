import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import 'appearance_page.dart';
import 'domo_tasks_page.dart';
import 'home_page.dart';
import 'new_task_page.dart';
import 'rail.dart';
import 'session_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'usage_page.dart';
import 'wall.dart';

/// 界面的几处，分栏时在图标栏上切换。
enum ShellPart { chats, usage, settings }

/// 首页和从它打开的各页，放在自己的 [Navigator] 里。确认框和整窗页面在外层，会盖住它们。
///
/// 平板横屏时分成两栏：[Navigator] 在右边，首页和设置首页的内容移到左边，它们自己那一层在右边换成空白页和外观。
/// 各页始终在同一个 [Navigator] 里，旋转时不重建。
class AppShell extends StatefulWidget {
  const AppShell(this.computers, {super.key});

  final Computers computers;

  /// 左栏的宽度，含图标栏。
  static const side = 320.0;

  /// 按窗口尺寸判断，键盘弹出时不变。
  static bool splits(Size window) => window.width > window.height && window.width >= 760 && window.height >= 480;

  static AppShellState of(BuildContext context) => switch (context) {
    StatefulElement(:final AppShellState state) => state,
    _ => context.findAncestorStateOfType<AppShellState>()!,
  };

  static void open(BuildContext context, Widget page) => of(context)._open(context, page);

  static _Scope? _scopeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Scope>();

  /// 外层有东西盖着。这时里面最上面一页的 `isCurrent` 仍为 true。
  static bool coveredOf(BuildContext context) => _scopeOf(context)!.covered;

  static bool splitOf(BuildContext context) => _scopeOf(context)?.split ?? false;

  /// 这一页要不要返回按钮。分栏时左栏和右栏最底层的没有。
  static bool backOf(BuildContext context) => !(_scopeOf(context)?.shell._atBottom(ModalRoute.of(context)!) ?? false);

  /// 分栏时右栏正显示这个对话。看它的原生子 Agent 或派出的任务时也算。
  static bool viewing(BuildContext context, Computer computer, String id) =>
      _scopeOf(context)?.shell._viewed == (computer, id);

  /// 分栏时右边正显示的那一类设置。
  static Widget? settingOf(BuildContext context) => _scopeOf(context)?.shell._setting;

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> {
  final _navigator = GlobalKey<NavigatorState>();
  late final _stack = _Stack(() => setState(() {}));

  /// 只建一次，换新的会让里面的页面全部重建。
  late final _pages = Navigator(
    key: _navigator,
    observers: [_stack],
    onGenerateRoute: (_) => ShellRoute(HomePage(widget.computers)),
  );

  bool _split = false;

  NavigatorState get navigator => _navigator.currentState!;

  List<Route<dynamic>> get _routes => _stack.routes;

  /// 现在这一处从哪一层开始。
  int get _base => _routes.lastIndexWhere((route) => route is ShellRoute && route.part != null);

  ShellPart get part =>
      _routes.whereType<ShellRoute>().map((route) => route.part).nonNulls.lastOrNull ?? ShellPart.chats;

  /// 分栏时从左栏打开，要换掉右栏里的内容。
  bool replaces(BuildContext context) => Navigator.of(context) != navigator;

  bool get split => _split;

  bool _atBottom(Route<dynamic> route) {
    if (!_split || !route.isActive) return false;
    final above = _routes.indexOf(route) - _base;
    // 对话下面没有别的可看。搜索和新建还能退回空白页。
    return above <= 0 ||
        above == 1 &&
            route is PageRoute &&
            (part == ShellPart.settings || route is ShellRoute && route.page is SessionPage);
  }

  (Computer, String)? get _viewed {
    if (!_split) return null;
    final (computer, session) = switch (_routes.whereType<ShellRoute>().lastOrNull?.page) {
      SessionPage(:final computer, :final session) => (computer, session),
      DomoTasksPage(:final computer, :final session) => (computer, session),
      _ => (null, null),
    };
    if (computer == null) return null;
    Session? own = session;
    while (own?.kind == SessionKind.subagent) {
      final parent = own!.parentSessionId;
      own = computer.sessions?.where((item) => item.id == parent).firstOrNull;
    }
    return own == null ? null : (computer, own.id);
  }

  Widget? get _setting => !_split || part != ShellPart.settings
      ? null
      : switch (_routes.elementAtOrNull(_base + 1)) {
          ShellRoute(:final page) => page,
          _ => _defaultSetting(widget.computers),
        };

  void _open(BuildContext from, Widget page) {
    if (!replaces(from)) {
      navigator.push(ShellRoute(page));
      return;
    }
    // 留着正在看的对话，返回时还在。
    navigator.pushAndRemoveUntil(
      ShellRoute(page, instant: true),
      (route) => route is ShellRoute && (route.part != null || route.page is SessionPage),
    );
  }

  /// 点图标栏。已经在这一处时回到对话，在对话里时收起或展开侧栏。
  void go(ShellPart to) {
    final from = part;
    if (from != ShellPart.chats) {
      _backToChats();
    } else if (to == ShellPart.chats) {
      widget.computers.view.sidebar = !widget.computers.view.sidebar;
    }
    if (to == from || to == ShellPart.chats) return;
    navigator.pushAndRemoveUntil(
      ShellRoute(to == ShellPart.usage ? UsagePage(widget.computers) : SettingsPage(widget.computers), instant: true),
      (route) => route is PageRoute,
    );
  }

  void startNew() {
    if (part != ShellPart.chats) _backToChats();
    _open(context, NewTaskPage(widget.computers));
  }

  void _backToChats() {
    final target = _routes[_base - 1];
    navigator.popUntil((route) => route == target);
  }

  /// 系统的返回只问外层，由外层转过来。
  void _back() {
    if (part == ShellPart.settings && _atBottom(_routes.last)) {
      _backToChats();
    } else {
      navigator.maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    _split = AppShell.splits(media.size);
    final listed = part == ShellPart.chats && widget.computers.view.sidebar;
    final left = !_split
        ? 0.0
        : listed || part == ShellPart.settings
        ? AppShell.side
        : Rail.width;
    return _Scope(
      shell: this,
      covered: !ModalRoute.isCurrentOf(context)!,
      split: _split,
      routes: _routes,
      child: NavigatorPopHandler<void>(
        // 分栏时最底层的对话不能退，返回直接退出 App。
        enabled: !(_split && part == ShellPart.chats && _routes.isNotEmpty && _atBottom(_routes.last)),
        onPopWithResult: (_) => _back(),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_split)
              SizedBox(
                width: left,
                child: MediaQuery.removePadding(
                  context: context,
                  removeRight: true,
                  child: _left(context, listed: listed),
                ),
              ),
            Expanded(
              key: _paneKey,
              // 里面的页面按自己这一栏的宽度排版。
              child: MediaQuery(
                data: _split
                    ? media
                          .removePadding(removeLeft: true)
                          .copyWith(size: Size(media.size.width - left, media.size.height))
                    : media,
                child: _pages,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static const _paneKey = ValueKey('pane');

  Widget _left(BuildContext context, {required bool listed}) {
    const width = AppShell.side - Rail.width;
    final line = BorderSide(color: context.colors['wall.line']);
    return Wall(
      bare: true,
      child: Container(
        foregroundDecoration: BoxDecoration(border: Border(right: line)),
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: Rail.width,
                child: Rail(this, badge: !listed),
              ),
              Positioned(
                left: Rail.width,
                top: 0,
                bottom: 0,
                width: width,
                child: MediaQuery(
                  data: MediaQuery.of(context)
                      .removePadding(removeLeft: true)
                      .copyWith(size: Size(width, MediaQuery.sizeOf(context).height)),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // 一直留着，收起或去了设置再回来，滚动和展开的位置不变。
                      Visibility(visible: listed, maintainState: true, child: HomePage(widget.computers)),
                      if (part == ShellPart.settings) SettingsPage(widget.computers),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 右栏里从下到上的各页和弹层。
class _Stack extends NavigatorObserver {
  _Stack(this.onChange);

  final VoidCallback onChange;
  List<Route<dynamic>> routes = const [];

  void _set(List<Route<dynamic>> next) {
    // 第一页在外壳第一次排版时放进来，不用通知。
    final first = routes.isEmpty;
    routes = next;
    if (!first) onChange();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _set([...routes, route]);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => didRemove(route, previousRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _set([...routes]..remove(route));

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _set([for (final route in routes) route == oldRoute ? newRoute! : route]);
}

class _Scope extends InheritedWidget {
  const _Scope({
    required this.shell,
    required this.covered,
    required this.split,
    required this.routes,
    required super.child,
  });

  final AppShellState shell;
  final bool covered;
  final bool split;
  final List<Route<dynamic>> routes;

  @override
  bool updateShouldNotify(_Scope old) => old.covered != covered || old.split != split || old.routes != routes;
}

/// 分栏时设置里先显示的那一类。
Widget _defaultSetting(Computers computers) => AppearancePage(computers.appearance, computers.view);

/// 外壳里的一页。
class ShellRoute extends MaterialPageRoute<void> {
  ShellRoute(this.page, {this.instant = false})
    : super(
        builder: (context) => switch (page) {
          HomePage() when AppShell.splitOf(context) => const _Blank(),
          SettingsPage(:final computers) when AppShell.splitOf(context) => _defaultSetting(computers),
          _ => page,
        },
      );

  final Widget page;

  /// 从左栏打开的直接换上，不滑动。
  final bool instant;

  /// 从这一页开始是哪一处，其他页属于下面那一处。
  ShellPart? get part => switch (page) {
    HomePage() => ShellPart.chats,
    UsagePage() => ShellPart.usage,
    SettingsPage() => ShellPart.settings,
    _ => null,
  };

  @override
  Duration get transitionDuration => instant ? Duration.zero : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration => instant ? Duration.zero : super.reverseTransitionDuration;

  /// 外层盖着确认框时，Android 的返回手势归确认框，不能退掉下面这一页。
  @override
  bool get popGestureEnabled {
    final scope = navigator!.context.getInheritedWidgetOfExactType<_Scope>()!;
    return super.popGestureEnabled && !scope.covered && !scope.shell._atBottom(this);
  }
}

/// 分栏时右栏里还没有对话。
class _Blank extends StatelessWidget {
  const _Blank();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Wall(
      child: Align(
        alignment: const Alignment(0, -0.5),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            Strings.of(context).splitHint,
            textAlign: TextAlign.center,
            style: context.sizes.page(context.colors.textPrimary),
          ),
        ),
      ),
    ),
  );
}
