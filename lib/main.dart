import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/strings.dart';
import 'state/computers.dart';
import 'ui/home_page.dart';
import 'ui/pair_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(TenonApp(await Computers.load()));
}

class TenonApp extends StatefulWidget {
  const TenonApp(this.computers, {super.key});

  final Computers computers;

  @override
  State<TenonApp> createState() => _TenonAppState();
}

class _TenonAppState extends State<TenonApp> {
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
    _lifecycle;
    _network;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _network.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Tenon',
    debugShowCheckedModeBanner: false,
    theme: tenonTheme(Brightness.light),
    darkTheme: tenonTheme(Brightness.dark),
    localizationsDelegates: const [Strings.delegate, ...GlobalMaterialLocalizations.delegates],
    supportedLocales: Strings.supportedLocales,
    home: ListenableBuilder(
      listenable: widget.computers,
      builder: (_, _) => widget.computers.all.isEmpty ? PairPage(widget.computers) : HomePage(widget.computers),
    ),
  );
}
