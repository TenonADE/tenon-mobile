import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/artifact_files.dart';
import '../state/computer.dart';
import '../state/session_panel.dart';
import 'app_shell.dart';
import 'html_run_page.dart';
import 'panel_surface_native.dart' if (dart.library.js_interop) 'panel_surface_web.dart';
import 'panel_theme.dart';
import 'question_card.dart';
import 'section.dart';
import 'terminal_page.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 对话里的内置面板。资源名、插件 ID 和面板 ID 相同，都由 App 的入口指定。
class SessionPanelPage extends StatefulWidget {
  const SessionPanelPage({
    required this.computer,
    required this.session,
    required this.pluginId,
    required this.title,
    required this.accepts,
    this.terminal,
    this.target,
    this.acceptsState,
    this.initialState,
    this.onState,
    this.onSession,
    this.closeOnBack = false,
    super.key,
  });

  final Computer computer;
  final Session session;
  final String pluginId;
  final String Function(Strings) title;
  final bool Function(Map<String, Object?>) accepts;
  final TerminalTabs? terminal;
  final PluginLink? target;
  final bool Function(Object?)? acceptsState;
  final Object? initialState;
  final ValueChanged<Object?>? onState;
  final void Function(BuildContext context, String sessionId)? onSession;
  final bool closeOnBack;

  @override
  State<SessionPanelPage> createState() => _SessionPanelPageState();
}

class _SessionPanelPageState extends State<SessionPanelPage> {
  SessionPanel? _panel;
  PanelProblem? _problem;
  PanelSurface? _surface;
  Widget? _view;
  Timer? _timeout;
  bool _ready = false;
  Object? _state;
  late OpenPluginPanelLocale _locale;
  late final _lifecycle = AppLifecycleListener(onResume: _resume);

  @override
  void initState() {
    super.initState();
    widget.computer.addListener(_sync);
    _lifecycle;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _locale = Localizations.localeOf(context).languageCode == 'zh'
        ? OpenPluginPanelLocale.zh
        : OpenPluginPanelLocale.en;
    _sync();
    if (_ready) _surface!.post({'type': 'environment', 'environment': panelEnvironment(context, embedded: true)});
  }

  void _resume() {
    if (_problem == PanelProblem.failed) {
      _retry();
    } else {
      _sync();
    }
  }

  void _sync() {
    final computer = widget.computer;
    final client = computer.client;
    final session = computer.sessions?.where((s) => s.id == widget.session.id).firstOrNull ?? widget.session;
    // 请求记录在 Agent 运行的电脑上，其余面板用的都是项目所在的电脑。
    final problem = panelProblem(
      computer.status,
      client,
      remote: widget.pluginId == 'requests' && session.remote != null,
    );
    final panels = problem == null ? client.panels : null;
    if (_panel?.panels == panels && (panels != null || _problem == problem)) return;
    _panel?.dispose();
    _panel = null;
    _clear();
    setState(() => _problem = problem);
    if (panels == null) return;
    final command = OpenPluginPanel(
      pluginId: widget.pluginId,
      viewId: widget.pluginId,
      sessionId: session.id,
      locale: _locale,
      state: widget.pluginId == 'requests' ? const {'basic': true} : widget.terminal?.state,
    );
    _panel = SessionPanel(panels, command, widget.accepts, _changed, (data) {
      if (widget.terminal?.update(data['payload']) == true) setState(() {});
      _surface?.post(data);
    });
    _timeout = Timer(const Duration(seconds: 30), _failed);
    unawaited(_panel!.start());
  }

  void _changed(PanelProblem? problem) {
    _clear();
    setState(() => _problem = problem);
    if (problem == null) unawaited(_load());
  }

  Future<void> _load() async {
    _timeout = Timer(const Duration(seconds: 15), _failed);
    final surface = _surface = PanelSurface(_receive, _failed);
    try {
      final html = await rootBundle.loadString('assets/${widget.pluginId}.html');
      if (surface != _surface) return;
      final view = await surface.build(html);
      if (surface == _surface) setState(() => _view = KeyedSubtree(key: ObjectKey(surface), child: view));
    } on Exception {
      if (surface == _surface) _failed();
    }
  }

  void _clear() {
    _timeout?.cancel();
    widget.terminal?.disconnected();
    _surface?.dispose();
    _surface = null;
    _view = null;
    _ready = false;
  }

  void _failed() => _panel?.failed();

  void _retry() {
    _panel?.dispose();
    _panel = null;
    _sync();
  }

  void _receive(Map<String, Object?> message) {
    if (!mounted || _surface == null) return;
    if (widget.terminal case final terminal?) {
      if (!terminal.receive(context, message, ready: _ready)) return;
    }
    final fields = switch (message['type']) {
      'copy' || 'send' => 3,
      'update' || 'open' => 2,
      _ => 1,
    };
    if (message.length != fields) return;
    switch (message) {
      // 系统在后台回收并重新加载了网页，旧通道不能接到空白的新页面上。
      case {'type': 'loaded'} when _ready:
        _retry();
      case {'type': 'loaded'}:
        _surface!.post({
          'type': 'init',
          'environment': panelEnvironment(context, embedded: true),
          'target': ?widget.target?.toJson(),
          'state': ?(_state ?? widget.initialState),
          if (widget.terminal != null) 'cwd': _panel!.cwd,
        });
      case {'type': 'ready'} when !_ready:
        _timeout?.cancel();
        setState(() => _ready = true);
        unawaited(_panel!.receive(message));
      case {'type': 'failed'}:
        _failed();
      case {'type': 'update', 'change': {'state': final state}}:
        if (_ready && (message['change'] as Map).length == 1 && (widget.acceptsState?.call(state) ?? true)) {
          _state = state;
          widget.onState?.call(state);
        }
      case {'type': 'open', 'link': {'type': 'artifactFile', 'path': String raw}}
          when _ready &&
              widget.pluginId == 'files' &&
              ModalRoute.isCurrentOf(context) == true &&
              !AppShell.coveredOf(context):
        final link = message['link'] as Map;
        final project = link['projectId'];
        if (link.length != (project == null ? 2 : 3) || project != null && (project is! String || project.isEmpty)) {
          return;
        }
        final path = artifactPath(raw);
        if (path == null || !isHtmlFile(path)) return;
        unawaited(
          openHtmlRun(
            context,
            widget.computer,
            widget.session,
            PluginArtifactFileLink(path: path, projectId: project as String?),
          ),
        );
      case {'type': 'open', 'link': {'type': 'url', 'url': String raw}}
          when _ready &&
              widget.pluginId == 'git' &&
              (message['link'] as Map).length == 2 &&
              ModalRoute.isCurrentOf(context) == true:
        final url = safeUrl(raw);
        if (url != null) unawaited(openUrl(url, Strings.of(context), ScaffoldMessenger.of(context)));
      case {'type': 'open', 'link': {'type': 'session', 'sessionId': String id}}
          when _ready &&
              widget.pluginId == 'git' &&
              (message['link'] as Map).length == 2 &&
              ModalRoute.isCurrentOf(context) == true:
        widget.onSession?.call(context, id);
      case {'type': 'close'} when ModalRoute.isCurrentOf(context) == true:
        Navigator.pop(context);
      case {'type': 'copy', 'text': final String text, 'id': final int id}
          when _ready && id > 0 && widget.pluginId != 'git':
        unawaited(_copy(_surface!, id, text));
      case {'type': 'send', 'id': int id} when id > 0:
      case {'type': 'received'}:
        unawaited(_panel!.receive(message));
    }
  }

  Future<void> _copy(PanelSurface surface, int id, String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      surface.post({'type': 'sent', 'id': id});
    } on PlatformException {
      surface.post({'type': 'sent', 'id': id, 'error': 'Unavailable'});
    }
  }

  @override
  void dispose() {
    widget.computer.removeListener(_sync);
    _lifecycle.dispose();
    _panel?.dispose();
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final title = widget.title(strings);
    final reason = switch (_problem) {
      PanelProblem.offline => strings.panelOffline,
      PanelProblem.ordinary => strings.panelOrdinary,
      PanelProblem.outdated => strings.panelOutdated,
      PanelProblem.disabled => strings.panelDisabled(title),
      PanelProblem.remote => strings.panelRemote,
      PanelProblem.failed => widget.terminal?.failure(_panel?.endReason, strings) ?? strings.panelFailed,
      null => null,
    };
    return PopScope(
      canPop: !_ready || widget.closeOnBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _surface?.post({'type': 'back'});
      },
      child: Scaffold(
        backgroundColor: context.colors['wall.panel'],
        body: SafeArea(
          child: Column(
            children: [
              PageBar(
                widget.terminal?.title(strings) ?? title,
                flat: true,
                trailing: widget.terminal?.menu(context, _panel, _retry),
              ),
              Divider(height: 1, thickness: 1, color: context.colors['wall.line']),
              Expanded(
                child: reason == null
                    ? _view ?? const Center(child: CircularProgressIndicator())
                    : Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(SpaceTokens.space16),
                          child: Column(
                            children: [
                              Text(
                                reason,
                                style: context.sizes.body(context.colors.textSecondary),
                                textAlign: TextAlign.center,
                              ),
                              if (_problem == PanelProblem.failed)
                                TextButton(onPressed: _retry, child: Text(strings.retry)),
                            ],
                          ),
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
