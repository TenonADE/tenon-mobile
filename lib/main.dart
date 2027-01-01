import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/strings.dart';
import 'state/computers.dart';
import 'state/web_page.dart';
import 'ui/android_update.dart';
import 'ui/app_shell.dart';
import 'ui/install_page.dart';
import 'ui/pair_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await prepareWebPage();
  runApp(TenonApp(await Computers.load(), installFirst: opensInMobileTab));
}

/// 普通手机（最短边小于 600）锁定竖屏，折叠屏展开和平板允许横竖屏。
bool locksPortrait(Size logicalSize) => logicalSize.shortestSide < 600;

class TenonApp extends StatefulWidget {
  const TenonApp(this.computers, {this.installFirst = false, super.key});

  final Computers computers;

  /// 配对前先引导添加到主屏幕。
  final bool installFirst;

  @override
  State<TenonApp> createState() => _TenonAppState();
}

class _TenonAppState extends State<TenonApp> with WidgetsBindingObserver {
  final _navigator = GlobalKey<NavigatorState>();
  late bool _installFirst = widget.installFirst;
  StreamSubscription<String>? _invites;
  String? _pendingInvite;
  bool? _portraitLocked;

  void _syncOrientation() {
    if (kIsWeb) return;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final view = views.first;
    if (view.physicalSize.isEmpty || view.devicePixelRatio <= 0) return;
    final lock = locksPortrait(view.physicalSize / view.devicePixelRatio);
    if (lock == _portraitLocked) return;
    _portraitLocked = lock;
    unawaited(
      SystemChrome.setPreferredOrientations(
        lock ? const [DeviceOrientation.portraitUp] : DeviceOrientation.values,
      ),
    );
  }

  void _openInvite(String link) {
    if (_installFirst && widget.computers.all.isEmpty) {
      setState(() => _pendingInvite = link);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _navigator.currentState?.push(
        MaterialPageRoute<void>(builder: (_) => PairPage(widget.computers, invitation: link)),
      );
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _skipInstall() {
    setState(() => _installFirst = false);
    if (_pendingInvite case final link?) {
      _pendingInvite = null;
      _openInvite(link);
    }
  }

  // 系统挂起 App 时会断开连接，回来后不等下次定时重试，也立即确认没断的连接还在。
  // 下拉通知栏或控制中心时只失去焦点，不算切到后台，回来只重试。
  late final _lifecycle = AppLifecycleListener(
    onHide: widget.computers.pause,
    onShow: widget.computers.resume,
    onResume: widget.computers.retryNow,
  );

  // 只当作“网络变了”的信号，不看内容。第一次给出的是当前状态，不算变化。
  late final _network = Connectivity().onConnectivityChanged.skip(1).listen((_) => widget.computers.networkChanged());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncOrientation();
    _lifecycle;
    _network;
    _invites = incomingInvites().listen(_openInvite);
    final updates = widget.computers.updates;
    if (updates != null && updates.automatic) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final context = _navigator.currentContext;
        if (context != null) checkAndroidUpdate(context, updates, startup: true);
      });
    }
  }

  @override
  void didChangeMetrics() {
    _syncOrientation();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lifecycle.dispose();
    _network.cancel();
    _invites?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appearance = widget.computers.appearance;
    return ListenableBuilder(
      listenable: appearance,
      builder: (_, home) => MaterialApp(
        title: 'Tenon',
        navigatorKey: _navigator,
        debugShowCheckedModeBanner: false,
        theme: tenonTheme(appearance, Brightness.light),
        darkTheme: tenonTheme(appearance, Brightness.dark),
        themeMode: ThemeMode.values.byName(appearance.mode.name),
        localizationsDelegates: const [Strings.delegate, ...GlobalMaterialLocalizations.delegates],
        supportedLocales: Strings.supportedLocales,
        // App 端用默认的，由它告诉系统。
        onNavigationNotification: kIsWeb
            ? (notification) {
                setCanGoBack(notification.canHandlePop);
                return true;
              }
            : null,
        // 手机状态栏的字跟着 App 的深浅，不跟系统。
        builder: (context, child) {
          setPageColor(context.colors.app);
          return AnnotatedRegion(
            value: Theme.of(context).brightness == Brightness.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            child: child!,
          );
        },
        home: home,
      ),
      child: ListenableBuilder(
        listenable: widget.computers,
        builder: (_, _) => widget.computers.all.isNotEmpty
            ? AppShell(widget.computers)
            : _installFirst
            ? InstallPage(onSkip: _skipInstall, invited: _pendingInvite != null)
            : PairPage(widget.computers),
      ),
    );
  }
}
