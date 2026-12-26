import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import 'connection_notice.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 仅在用户进入本页后才主动验证。所有设置都留在被连接的电脑上。
class AwayPage extends StatefulWidget {
  const AwayPage(this.computer, {super.key});
  final Computer computer;

  @override
  State<AwayPage> createState() => _AwayPageState();
}

class _AwayPageState extends State<AwayPage> {
  late final AppLifecycleListener _lifecycle;
  final _scroll = ScrollController();
  late String? _tailscale;
  String? _relay;
  Completer<void>? _checking;
  CheckPath? _selected;
  ({CheckPath path, bool connected, bool away})? _result;
  bool _guide = false;
  bool _more = false;

  @override
  void initState() {
    super.initState();
    _tailscale = widget.computer.host.tailscaleAddress;
    _relay = widget.computer.host.relay?.url;
    widget.computer.addListener(_routesChanged);
    _lifecycle = AppLifecycleListener(onResume: () => _check(_selected ?? (_guide ? CheckPath.tailscale : null)));
  }

  @override
  void dispose() {
    _checking?.complete();
    _scroll.dispose();
    _lifecycle.dispose();
    widget.computer.removeListener(_routesChanged);
    super.dispose();
  }

  void _routesChanged() {
    final address = widget.computer.host.tailscaleAddress;
    final relay = widget.computer.host.relay?.url;
    if (address == _tailscale && relay == _relay) return;
    final unaffected = switch (_selected) {
      CheckPath.relay => relay == _relay,
      CheckPath.tailscale => address == _tailscale,
      _ => false,
    };
    _relay = relay;
    _tailscale = address;
    if (unaffected) {
      setState(() {});
      return;
    }
    if (_selected != CheckPath.relay && address != null && (_guide || _result != null || _checking != null)) {
      _check(CheckPath.tailscale);
    } else {
      _checking?.complete();
      setState(() {
        _checking = null;
        _result = null;
      });
    }
  }

  // 系统没有给出明确的蜂窝网络信号时，不能据此断言离开 Wi-Fi 一定能连。
  Future<bool> _cellular() async {
    try {
      final types = await Connectivity().checkConnectivity();
      return types.contains(ConnectivityResult.mobile) &&
          !types.contains(ConnectivityResult.wifi) &&
          !types.contains(ConnectivityResult.ethernet);
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> _check([CheckPath? selected, bool switched = false]) async {
    _selected = selected;
    if (_scroll.hasClients && _scroll.offset > 0) {
      unawaited(_scroll.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut));
    }
    final computer = widget.computer;
    var path =
        selected ??
        (_tailscale != null
            ? CheckPath.tailscale
            : computer.host.relay != null
            ? CheckPath.relay
            : CheckPath.direct);
    _checking?.complete();
    final attempt = Completer<void>();
    setState(() {
      _checking = attempt;
      _result = null;
    });
    final cellular = await _cellular();
    if (attempt.isCompleted) return;
    var connected = await computer.checkPath(path, cancelled: attempt.future);
    if (!connected &&
        !attempt.isCompleted &&
        selected == null &&
        path == CheckPath.tailscale &&
        computer.host.relay != null) {
      path = CheckPath.relay;
      connected = await computer.checkPath(path, cancelled: attempt.future);
    }
    final away = connected && (switched || (cellular && await _cellular()));
    if (attempt.isCompleted) return;
    setState(() {
      _checking = null;
      _result = (path: path, connected: connected, away: away);
    });
  }

  Future<void> _download() async {
    final url = switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'https://apps.apple.com/app/tailscale/id1470499037',
      TargetPlatform.android => 'https://play.google.com/store/apps/details?id=com.tailscale.ipn',
      _ => 'https://tailscale.com/download',
    };
    try {
      if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) return;
    } on PlatformException {
      // 没有应用接手时保留教程。
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Strings.of(context).urlOpenFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = context.colors;
    final computer = widget.computer;
    final meta = context.sizes.meta(colors.textSecondary);
    const inset = EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space12);
    Widget note(String text) => Padding(
      padding: inset,
      child: Text(text, style: meta),
    );
    final outcome = switch (_result) {
      null => null,
      (path: CheckPath.tailscale, connected: false, away: _) => s.awayTsMiss,
      (path: CheckPath.relay, connected: false, away: _) => s.awayRelayVerifyFail,
      (path: _, connected: false, away: _) => s.awayCheckFail,
      (path: CheckPath.tailscale, connected: true, away: final away) => away ? s.awayTsReady : s.awayKnownTs,
      (path: CheckPath.relay, connected: true, away: final away) => away ? s.awayRelayReady : s.awayRelayLocal,
      (path: CheckPath.direct, connected: true, away: final away) => away ? s.awayCheckOk : s.awayCheckLocal,
    };
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              children: [
                PageBar(s.awayTitle),
                Expanded(
                  child: ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.only(bottom: SpaceTokens.space24),
                    children: [
                      Section(
                        title: computer.host.name,
                        children: [
                          Padding(
                            padding: inset,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: SpaceTokens.space12,
                              children: [
                                ListenableBuilder(
                                  listenable: computer,
                                  builder: (context, _) => Row(
                                    spacing: SpaceTokens.space8,
                                    children: [
                                      Dot(connectionColor(colors, computer.status)),
                                      Expanded(
                                        child: Text(
                                          computerConnectionState(s, computer),
                                          style: context.sizes.ui(colors.textPrimary),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    outcome ?? s.awayInstructions,
                                    style: context.sizes.meta(
                                      _result?.connected == false ? colors.error : colors.textSecondary,
                                    ),
                                  ),
                                ),
                                FilledButton(
                                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                                  onPressed: _checking == null ? _check : null,
                                  child: Text(_checking == null ? s.awayCheck : s.awayChecking),
                                ),
                                if (_result case (path: final path, connected: true, away: false))
                                  TextButton(onPressed: () => _check(path, true), child: Text(s.awayConfirmSwitched)),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Section(
                        divided: true,
                        children: [
                          SettingRow(
                            s.awaySetupTs,
                            expanded: _guide,
                            icon: PhosphorIcons.globe,
                            onTap: () => setState(() => _guide = !_guide),
                          ),
                          if (_guide) ...[
                            note(_tailscale == null ? s.awayTsA : s.awayTsSkip),
                            Padding(
                              padding: inset,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: SpaceTokens.space8,
                                children: [
                                  Text(s.awayTsB, style: meta),
                                  OutlinedButton.icon(
                                    onPressed: _download,
                                    icon: const Icon(PhosphorIcons.arrowSquareOut),
                                    label: Text(s.awayDownloadMobile),
                                  ),
                                  Text(s.awayTsBack, style: meta),
                                ],
                              ),
                            ),
                            SettingRow(
                              s.awayTsTest,
                              onTap: _checking == null ? () => _check(CheckPath.tailscale) : null,
                            ),
                            note(s.awayTsD),
                            if (defaultTargetPlatform == TargetPlatform.iOS) note(s.awayApple),
                            if (defaultTargetPlatform == TargetPlatform.android) note(s.awayAndroid),
                          ],
                          SettingRow(
                            s.awayMorePaths,
                            expanded: _more,
                            icon: PhosphorIcons.slidersHorizontal,
                            onTap: () => setState(() => _more = !_more),
                          ),
                          if (_more) ...[
                            note(s.awayRelayNote),
                            if (computer.host.relay != null) ...[
                              SettingRow(
                                s.awayVerifyRelay,
                                onTap: _checking == null ? () => _check(CheckPath.relay) : null,
                              ),
                              note(s.awayRelayProof),
                            ],
                          ],
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space24),
                        child: Text(s.awayAwake, style: meta),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
