import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import 'appearance_page.dart';
import 'domo_page.dart';
import 'domo_tasks_page.dart';
import 'artifacts_page.dart';
import 'home_page.dart';
import 'new_task_page.dart';
import 'rail.dart';
import 'session_list_page.dart';
import 'session_page.dart';
import 'session_panel_page.dart';
import 'settings_page.dart';
import 'theme.dart';
import 'usage_page.dart';
import 'wall.dart';

/// 界面的几处，分栏时在图标栏上切换。
enum ShellPart { chats, usage, artifacts, settings }

/// 首页和从它打开的各页，放在自己的 [Navigator] 里。确认框和整窗页面在外层，会盖住它们。
///
/// 平板横屏时分成两栏：[Navigator] 在右边，首页和设置首页的内容移到左边，它们自己那一层在右边换成空白页和外观。
/// 各页始终在同一个 [Navigator] 里，旋转时不重建。分栏时搜索和已归档盖在左栏的列表上，不进 [Navigator]。
class AppShell extends StatefulWidget {
  const AppShell(this.computers, {super.key});

  final Computers computers;

  /// 左栏的宽度，含图标栏。
  static const side = 320.0;

  /// 按窗口尺寸判断，键盘弹出时不变。
  static bool splits(Size window) => window.width > window.height && window.width >= 760 && window.height >= 480;

  static AppShellState? maybeOf(BuildContext context) => switch (context) {
    StatefulElement(:final AppShellState state) => state,
    _ => context.findAncestorStateOfType<AppShellState>(),
  };

  static AppShellState of(BuildContext context) => maybeOf(context)!;

  static void open(BuildContext context, Widget page) => of(context)._open(context, page);

  static _Scope? _scopeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Scope>();

  /// 外层有东西盖着。这时里面最上面一页的 `isCurrent` 仍为 true。
  static bool coveredOf(BuildContext context) => _scopeOf(context)!.covered;

  static bool splitOf(BuildContext context) => _scopeOf(context)?.split ?? false;

  /// 在分栏时的左栏里。
  static bool sideOf(BuildContext context) => splitOf(context) && of(context).replaces(context);

  /// 盖在对话列表上的搜索或已归档。
  static SessionListPage? listOf(BuildContext context) => _scopeOf(context)?.list;

  /// 这一页要不要返回按钮。分栏时左栏和右栏最底层的没有。
  static bool backOf(BuildContext context) => !(_scopeOf(context)?.shell._atBottom(ModalRoute.of(context)!) ?? false);

  /// 分栏时右栏正显示这个对话。看它的原生子 Agent 或派出的任务时也算。
  static bool viewing(BuildContext context, Computer computer, String id) =>
      splitOf(context) && of(context)._viewed == (computer, id);

  /// 分栏时右边正显示的那一类设置。
  static Widget? settingOf(BuildContext context) => _scopeOf(context)?.shell._setting;

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> {
  final _navigator = GlobalKey<NavigatorState>();
  late final _stack = _Stack(_onRoutes);

  /// 只建一次，换新的会让里面的页面全部重建。
  late final _pages = Navigator(
    key: _navigator,
    observers: [_stack],
    onGenerateRoute: (_) => ShellRoute(HomePage(widget.computers)),
  );

  bool _split = false;
  SessionListPage? _list;
  StreamSubscription<(Computer, Set<String>)>? _deletedSub;

  @override
  void initState() {
    super.initState();
    _deletedSub = widget.computers.deletedSessions.listen((event) {
      if (!mounted) return;
      _onSessionsDeleted(event.$1, event.$2);
    });
  }

  @override
  void dispose() {
    unawaited(_deletedSub?.cancel());
    super.dispose();
  }

  /// 会话被永久删除后，自动移除导航栈上所有涉及它们的页面，确保用户安全切离。
  void _onSessionsDeleted(Computer target, Set<String> ids) {
    bool matches(Route<dynamic>? route) => switch (route) {
      ShellRoute(
        page: SessionPage(:final computer, :final session) ||
            DomoPage(:final computer, session: final session?) ||
            DomoTasksPage(:final computer, :final session) ||
            SessionPanelPage(:final computer, :final session),
      ) =>
        computer == target && ids.contains(session.id),
      _ => false,
    };
    final pages = _routes.skip(1).takeWhile((route) => route is! ShellRoute || route.part == null).toList();
    for (final route in pages.reversed) {
      if (matches(route)) navigator.removeRoute(route);
    }
  }

  /// 跑完后刚看过、还没离开的对话，留在“待查看”里。
  String? reviewing;

  NavigatorState get navigator => _navigator.currentState!;

  List<Route<dynamic>> get _routes => _stack.routes;

  /// 现在这一处从哪一层开始。
  int get _base => _routes.lastIndexWhere((route) => route is ShellRoute && route.part != null);

  ShellPart get part =>
      _routes.whereType<ShellRoute>().map((route) => route.part).nonNulls.lastOrNull ?? ShellPart.chats;

  /// 分栏时从左栏打开，要换掉右栏里的内容。
  bool replaces(BuildContext context) => Navigator.of(context) != _navigator.currentState;

  bool get split => _split;

  bool _atBottom(Route<dynamic> route) {
    if (!_split || !route.isActive) return false;
    final above = _routes.indexOf(route) - _base;
    // 对话下面没有别的可看。搜索和新建还能退回空白页。
    return above <= 0 ||
        above == 1 &&
            route is PageRoute &&
            (part == ShellPart.settings || part == ShellPart.chats && route is ShellRoute && route.page is SessionPage);
  }

  /// 最上面一页是哪个对话。
  (Computer, String)? get _viewed {
    final (computer, session) = switch (_routes.whereType<ShellRoute>().lastOrNull?.page) {
      SessionPage(:final computer, :final session) => (computer, session),
      DomoPage(:final computer, session: final session?) => (computer, session),
      DomoTasksPage(:final computer, :final session) => (computer, session),
      SessionPanelPage(:final computer, :final session) => (computer, session),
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

  (Computer, String)? _last;

  void _onRoutes() {
    final viewed = _viewed;
    // 分栏时换成别的对话，或去了新建、用量、设置，都算离开。
    if (_last case (final computer, final id) when _split && viewed != _last) {
      if (computer.conversation(id).timeline != null) computer.leave(id);
    }
    _last = viewed;
    setState(() {
      if (viewed?.$2 != reviewing) reviewing = null;
    });
  }

  /// 正在看的对话跑完，用户看到了结果。
  void reviewed(String id) {
    if (_viewed?.$2 == id) reviewing = id;
  }

  /// 这些对话归档了，右栏不再留着：正在看的回到空白，压在下面的去掉。返回正在看的那个，撤销时再 [reopen]。
  SessionPage? archived(Set<String> ids) {
    bool gone(Route<dynamic>? route) => switch (route) {
      ShellRoute(
        page: SessionPage(:final session) ||
            DomoPage(session: final session?) ||
            DomoTasksPage(:final session) ||
            SessionPanelPage(:final session),
      ) =>
        ids.contains(session.id),
      _ => false,
    };
    final pages = _routes.skip(1).takeWhile((route) => route is! ShellRoute || route.part == null).toList();
    final viewed = gone(pages.whereType<ShellRoute>().lastOrNull);
    for (final route in pages) {
      if (viewed || gone(route)) navigator.removeRoute(route);
    }
    if (!viewed) return null;
    return pages
        .whereType<ShellRoute>()
        .map((route) => route.page)
        .whereType<SessionPage>()
        .where((page) => page.session.kind != SessionKind.subagent)
        .lastOrNull;
  }

  /// 右栏还空着才打开。
  void reopen(SessionPage page) {
    if (_split && _routes.length == 1) SessionPage.open(context, page.computer, page.session);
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
    if (page is SessionListPage) return setState(() => _list = page);
    // 留着正在看的对话，返回时还在。
    navigator.pushAndRemoveUntil(
      ShellRoute(page, instant: true),
      (route) => route is ShellRoute && (route.part != null || route.page is SessionPage),
    );
  }

  void closeList() => setState(() => _list = null);

  /// 返回时关掉搜索或已归档：右栏已经没有上一层，或单列时正盖着首页。
  bool get _closesList =>
      _list != null &&
      part == ShellPart.chats &&
      (_split ? widget.computers.view.sidebar && _atBottom(_routes.last) : _routes.length == 1);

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
      ShellRoute(switch (to) {
        ShellPart.usage => UsagePage(widget.computers),
        ShellPart.artifacts => ArtifactsPage(widget.computers),
        ShellPart.settings => SettingsPage(widget.computers),
        ShellPart.chats => HomePage(widget.computers),
      }, instant: true),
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
    if (_closesList) {
      closeList();
    } else if (part == ShellPart.settings && _atBottom(_routes.last)) {
      _backToChats();
    } else {
      navigator.maybePop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _split = AppShell.splits(MediaQuery.sizeOf(context));
    if (!_split) return;
    // 单列时打开的搜索和已归档移到左栏。
    for (final route in _routes.toList()) {
      if (route case ShellRoute(page: final SessionListPage page)) {
        _list = page;
        navigator.removeRoute(route);
      }
    }
  }

  KeyEventResult _shortcut(FocusNode _, KeyEvent event) {
    // 外层的确认框和内层的底部菜单分别由两个 Navigator 管。
    final route = _routes.last;
    if (event is! KeyDownEvent || !ModalRoute.of(context)!.isCurrent || route is! ShellRoute) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final apple = Theme.of(context).platform == TargetPlatform.iOS;
    if (keys.isAltPressed || keys.isShiftPressed || keys.isMetaPressed != apple || keys.isControlPressed == apple) {
      return KeyEventResult.ignored;
    }
    final page = route.page;
    final computers = widget.computers;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.keyN:
        if (page is NewTaskPage) break;
        if (_split) {
          startNew();
        } else {
          navigator.push(ShellRoute(NewTaskPage(computers)));
        }
      case LogicalKeyboardKey.keyB when _split && part == ShellPart.chats:
        go(ShellPart.chats);
      case LogicalKeyboardKey.keyK:
        if (_split) {
          if (part != ShellPart.chats) _backToChats();
          if (!computers.view.sidebar) computers.view.sidebar = true;
        }
        final current = _split ? _list : page;
        if (current is SessionListPage && !current.archived) {
          current.focusSearch();
        } else if (_split) {
          _open(context, SessionListPage(computers));
        } else {
          navigator.push(ShellRoute(SessionListPage(computers)));
        }
      case LogicalKeyboardKey.comma:
        if (part == ShellPart.settings) break;
        if (_split) {
          go(ShellPart.settings);
        } else {
          navigator.push(ShellRoute(SettingsPage(computers)));
        }
      case LogicalKeyboardKey.bracketLeft:
        if (_closesList || part != ShellPart.chats || !_atBottom(_routes.last)) _back();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(canRequestFocus: false, onKeyEvent: _shortcut, child: _layout(context));

  Widget _layout(BuildContext context) {
    final media = MediaQuery.of(context);
    final listed = part == ShellPart.chats && widget.computers.view.sidebar;
    final left = _left;
    return _Scope(
      shell: this,
      covered: !ModalRoute.isCurrentOf(context)!,
      split: _split,
      routes: _routes,
      list: _list,
      child: PopScope<void>(
        canPop: !_closesList,
        child: NavigatorPopHandler<void>(
          // 分栏时最底层的对话不能退，返回直接退出 App。
          enabled: !(_split && part == ShellPart.chats && _routes.isNotEmpty && _atBottom(_routes.last)),
          onPopWithResult: (_) => _back(),
          child: Wall(
            shown: _split,
            chat: _routes.whereType<ShellRoute>().lastOrNull?.page is SessionPage,
            side: left,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_split)
                  SizedBox(
                    width: left,
                    child: MediaQuery.removePadding(
                      context: context,
                      removeRight: true,
                      child: _side(context, listed: listed),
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
                    child: Theme(data: _split ? _paneTheme(context) : Theme.of(context), child: _pages),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const _paneKey = ValueKey('pane');

  /// 左栏现在的宽度，单列时是 0。
  double get _left => !_split
      ? 0
      : part == ShellPart.settings || part == ShellPart.chats && widget.computers.view.sidebar
      ? AppShell.side
      : Rail.width;

  /// 右栏的页面没有自己的底色，透出外壳的背景。
  ThemeData _paneTheme(BuildContext context) => Theme.of(context).copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        TargetPlatform.android: const _PaneTransitions(
          PredictiveBackPageTransitionsBuilder(fallbackColor: Colors.transparent),
        ),
        TargetPlatform.iOS: _PaneTransitions(const PageTransitionsTheme().builders[TargetPlatform.iOS]!),
      },
    ),
  );

  Widget _side(BuildContext context, {required bool listed}) {
    const width = AppShell.side - Rail.width;
    final line = BorderSide(color: context.colors['wall.line']);
    return ColoredBox(
      color: context.colors['wall.side'],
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
                child: Rail(this, badge: !listed || _list != null),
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
                      Visibility(visible: listed, maintainState: true, child: _Chats(widget.computers)),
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

/// 右栏里切换页面的动画，和系统的一样。各页透明，移动时要带上自己那一块背景，才不和下面那页叠在一起。
class _PaneTransitions extends PageTransitionsBuilder {
  const _PaneTransitions(this._system);

  final PageTransitionsBuilder _system;

  @override
  Duration get transitionDuration => _system.transitionDuration;

  @override
  Duration get reverseTransitionDuration => _system.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => _system.delegatedTransition;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final Size(:width, :height) = MediaQuery.sizeOf(context);
    final side = AppShell.of(context)._left;
    return _system.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      Stack(
        fit: StackFit.passthrough,
        children: [
          if (animation.value < 1)
            Positioned(
              top: 0,
              right: 0,
              width: side + width,
              height: height,
              child: WallPaper(
                side: side,
                chat: switch (route) {
                  ShellRoute(page: SessionPage()) => true,
                  _ => false,
                },
              ),
            ),
          child,
        ],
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
    required this.list,
    required super.child,
  });

  final AppShellState shell;
  final bool covered;
  final bool split;
  final List<Route<dynamic>> routes;
  final SessionListPage? list;

  @override
  bool updateShouldNotify(_Scope old) =>
      old.covered != covered || old.split != split || old.routes != routes || old.list != list;
}

/// 首页，上面可以盖着搜索或已归档。首页一直留着，关掉后滚动和展开的位置不变。
///
/// 分栏时在左栏。单列时只有分栏时打开、旋转后还没关的才盖在这里，其余是单独一页。
class _Chats extends StatelessWidget {
  const _Chats(this.computers);

  final Computers computers;

  @override
  Widget build(BuildContext context) {
    final list = AppShell.listOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        Visibility(visible: list == null, maintainState: true, child: HomePage(computers)),
        // 自己一个焦点范围，打开时输入框才能抢到右栏的焦点。
        if (list != null) FocusScope(child: list),
      ],
    );
  }
}

/// 分栏时设置里先显示的那一类。
Widget _defaultSetting(Computers computers) => AppearancePage(computers.appearance, computers.view);

/// 外壳里的一页。
class ShellRoute extends MaterialPageRoute<void> {
  ShellRoute(this.page, {this.instant = false})
    : super(
        builder: (context) => switch (page) {
          HomePage(:final computers) => AppShell.splitOf(context) ? const _Blank() : _Chats(computers),
          SettingsPage(:final computers) when AppShell.splitOf(context) => _defaultSetting(computers),
          // 正要移到左栏，这一层还没拆掉。
          SessionListPage() when AppShell.splitOf(context) => const SizedBox(),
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
    ArtifactsPage() => ShellPart.artifacts,
    SettingsPage() => ShellPart.settings,
    _ => null,
  };

  /// 盖上别的页面就算离开这个对话，弹层和图片不算。
  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    if (nextRoute is! ShellRoute) return;
    if (page case SessionPage(:final computer, :final session)) {
      if (nextRoute.page case DomoPage(session: final target?) when target.id == session.id) return;
      computer.conversation(session.id).leave();
    }
  }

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
    backgroundColor: Colors.transparent,
    body: Align(
      alignment: const Alignment(0, -0.5),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 12),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        child: Text(
          Strings.of(context).splitHint,
          textAlign: TextAlign.center,
          style: context.sizes.page(context.colors.textPrimary),
        ),
      ),
    ),
  );
}
