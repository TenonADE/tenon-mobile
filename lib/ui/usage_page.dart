import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart' show OpenPluginPanelLocale;

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computers.dart';
import '../state/usage_hosts.dart';
import 'app_shell.dart';
import 'panel_surface_native.dart' if (dart.library.js_interop) 'panel_surface_web.dart';
import 'panel_theme.dart';
import 'section.dart';

/// 焦点移入 WebView 时 Flutter 也会进入 inactive，页面仍然可见。
bool usageVisible(bool current, AppLifecycleState? state) =>
    current && (state == AppLifecycleState.resumed || state == AppLifecycleState.inactive);

/// 用量，手机、分屏和平板按 WebView 实际宽度布局。
class UsagePage extends StatefulWidget {
  const UsagePage(this.computers, {super.key});

  final Computers computers;

  @override
  State<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends State<UsagePage> {
  late final _vault = widget.computers.vault;
  final _settings = <String, Object?>{};
  late final _surface = PanelSurface.usage(_receive, _failed);
  late final _lifecycle = AppLifecycleListener(onStateChange: (_) => _visibility());
  UsageHosts? _hosts;
  Widget? _view;
  bool _error = false;
  bool _loaded = false;
  bool _current = true;
  bool _started = false;
  Timer? _timeout;

  bool get _active => usageVisible(_current, WidgetsBinding.instance.lifecycleState);

  @override
  void initState() {
    super.initState();
    _lifecycle;
    widget.computers.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) ?? true;
    if (!_started) {
      _started = true;
      unawaited(_load());
    } else if (_loaded) {
      _surface.post({'type': 'environment', 'environment': panelEnvironment(context)});
      _surface.post({'type': 'closable', 'closable': AppShell.backOf(context)});
      _visibility();
    }
  }

  Future<void> _load() async {
    _timeout = Timer(const Duration(seconds: 15), _failed);
    try {
      final html = await rootBundle.loadString('assets/usage.html');
      _settings.addAll(await _vault.usage());
      if (!mounted || _error) return;
      final view = await _surface.build(html);
      if (mounted && !_error) setState(() => _view = view);
    } on Exception {
      _failed();
    }
  }

  void _failed() {
    if (!mounted || _error) return;
    _timeout?.cancel();
    _hosts?.detach(_surface.post);
    _hosts = null;
    _loaded = false;
    _surface.dispose();
    setState(() => _error = true);
  }

  void _visibility() {
    if (_loaded) _surface.post({'type': 'active', 'active': _active});
  }

  void _receive(Map<String, Object?> message) {
    if (!mounted || _error) return;
    switch (message['type']) {
      case 'loaded':
        _loaded = true;
        _surface.post({
          'type': 'init',
          'environment': panelEnvironment(context),
          'active': _active,
          'closable': AppShell.backOf(context),
          'state': ?_settings['state'],
          'pricing': ?_settings['pricing'],
        });
      case 'ready':
        _timeout?.cancel();
        _hosts?.detach(_surface.post);
        final locale = Localizations.localeOf(context).languageCode;
        _hosts = widget.computers.usage
          ..attach(_surface.post, locale == 'zh' ? OpenPluginPanelLocale.zh : OpenPluginPanelLocale.en);
        _sync();
      case 'close':
        Navigator.pop(context);
      case 'update':
        if (message['change'] case {'state': final Map state}) _save('state', state);
      case 'pricing':
        if (message['pricing'] case final Map pricing) _save('pricing', pricing);
      case 'send' || 'received':
        unawaited(_hosts?.receive(message));
    }
  }

  void _save(String key, Object value) {
    _settings[key] = value;
    unawaited(_vault.saveUsage(_settings));
  }

  void _sync() {
    _hosts?.sync([
      for (final c in widget.computers.shown)
        (id: c.host.id, name: c.host.name, online: c.status == ConnectionStatus.open, panels: c.client.panels),
    ]);
  }

  @override
  void dispose() {
    _timeout?.cancel();
    widget.computers.removeListener(_sync);
    _lifecycle.dispose();
    _hosts?.detach(_surface.post);
    if (!_error) _surface.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: SafeArea(
        child: _error || _view == null
            ? Column(
                children: [
                  PageBar(strings.usageStatistics),
                  Expanded(
                    child: Center(child: _error ? Text(strings.usageLoadFailed) : const CircularProgressIndicator()),
                  ),
                ],
              )
            : PopScope(
                canPop: false,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) {
                    if (_hosts == null) {
                      Navigator.pop(context);
                    } else {
                      _surface.post({'type': 'back'});
                    }
                  }
                },
                child: _view!,
              ),
      ),
    );
  }
}
