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
  late final _lifecycle = AppLifecycleListener(
    onHide: widget.computers.pause,
    onShow: widget.computers.resume,
    onResume: widget.computers.retryNow,
  );

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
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
