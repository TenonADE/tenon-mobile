import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/artifact_files.dart';
import '../state/bar_reveal.dart';
import '../state/canvas_pager.dart';
import '../state/computer.dart';
import '../state/message_input.dart';
import '../state/notes.dart';
import '../state/view_settings.dart';
import 'action_sheet.dart';
import 'app_shell.dart';
import 'artifact_bar.dart';
import 'fold.dart';
import 'new_task_page.dart';
import 'note_reader.dart';
import 'question_card.dart';
import 'artifact_surface.dart';
import 'artifact_theme.dart';
import 'confirm.dart';
import 'line_icon.dart';
import 'session_links.dart';
import 'session_page.dart';
import 'theme.dart';
import 'tokens.gen.dart';

String artifactMessage(Strings strings, ArtifactProblem problem) => switch (problem) {
  ArtifactProblem.disabled => strings.artifactDisabled,
  ArtifactProblem.offline => strings.artifactOffline,
  ArtifactProblem.ordinary => strings.artifactOrdinary,
  ArtifactProblem.outdated => strings.artifactOutdated,
  ArtifactProblem.tooLarge => strings.artifactTooLarge,
  ArtifactProblem.failed => strings.artifactFailed,
  ArtifactProblem.sandbox => strings.artifactSandbox,
  ArtifactProblem.unsupported => strings.artifactUnsupported,
};

bool isHtmlFile(String path) => RegExp(r'\.html?$', caseSensitive: false).hasMatch(path);

/// 点“查看源码”返回 true。文件面板本身已经在显示源码，只有从正文进入时才另开面板。
Future<bool?> openHtmlRun(BuildContext context, Computer computer, Session session, PluginArtifactFileLink target) {
  return Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(
      builder: (_) => HtmlRunPage(
        view: AppShell.of(context).widget.computers.view,
        computer: computer,
        session: session,
        target: target,
      ),
    ),
  );
}

/// 卡片始终打开发布时那一版。引用没有版本号，打开时才解析最新版本。
Future<void> openArtifact(
  BuildContext context,
  Computer computer,
  String id,
  String title, {
  int? version,
  String? entry,
  String? filter,
}) async {
  // 编辑会改变列表排序，原卡片可能已滚出视口或被当前筛选隐藏。
  final shell = AppShell.of(context);
  // 从对话里的卡片或引用打开时才有，用来回到这个对话。
  final chat = SessionScope.maybeOf(context);
  final action = await Navigator.of(context, rootNavigator: true).push<Object>(
    MaterialPageRoute(
      builder: (_) => HtmlRunPage.artifact(
        view: shell.widget.computers.view,
        computer: computer,
        id: id,
        title: title,
        version: version,
        entry: entry,
        canRevise: chat?.conversation.canCite,
      ),
    ),
  );
  if (!shell.mounted || action == null) return;
  if (action case final SessionMention ref) {
    SessionPage.open(shell.context, chat!.computer, chat.session);
    if (chat.conversation.canCite(ref)) chat.conversation.draft.cite(ref, chat.computer.host.deviceId);
    return;
  }
  final computers = shell.widget.computers;
  if (shell.split && shell.part == ShellPart.workbench) shell.go(ShellPart.chats);
  if (action case (final Computer host, final String sessionId)) {
    await SessionLink.open(shell.context, host, sessionId, host.find(sessionId, on: host)?.session);
  } else if (action case (final ArtifactDetail detail, final Conversion? conversion)) {
    final current = computer.artifacts[id];
    final (host, project) = artifactTarget(
      computer,
      current == null ? detail.projectId : current.projectId,
      computers.shown,
      filter,
    );
    shell.navigator.push(
      ShellRoute(
        NewTaskPage(
          computers,
          computer: host,
          projectId: project?.id,
          noProject: project == null,
          card: computer.resource('artifact', id, current?.title ?? detail.title, pinned: true),
          conversion: conversion,
        ),
      ),
    );
  }
}

String artifactKind(Strings s, ArtifactKind kind) => switch (kind) {
  .note => s.notes,
  .canvas => s.artifactCanvas,
  .html => s.artifactPage,
};

LineIconData artifactIcon(ArtifactKind? kind) => switch (kind) {
  .note => LineIcons.article,
  .canvas => LineIcons.stack,
  .html => LineIcons.fileCode,
  null => LineIcons.cube,
};

class HtmlRunPage extends StatefulWidget {
  const HtmlRunPage({
    required this.view,
    required this.computer,
    required Session this.session,
    required PluginArtifactFileLink this.target,
    super.key,
  }) : snapshot = null,
       canRevise = null;

  const HtmlRunPage.artifact({
    required this.view,
    required this.computer,
    required String id,
    required String title,
    int? version,
    String? entry,
    this.canRevise,
    super.key,
  }) : session = null,
       target = null,
       snapshot = (id: id, title: title, version: version, entry: entry);

  final ViewSettings view;
  final Computer computer;
  final Session? session;
  final PluginArtifactFileLink? target;
  final ({String id, String title, int? version, String? entry})? snapshot;

  /// 打开它的那个对话现在能不能引用它，不是从对话打开的为 null。
  final bool Function(SessionMention ref)? canRevise;

  @override
  State<HtmlRunPage> createState() => _HtmlRunPageState();
}

class _HtmlRunPageState extends State<HtmlRunPage> {
  final _canvas = CanvasPager();
  final _reveal = BarReveal();
  Timer? _settling;
  ArtifactSurface? _surface;
  ArtifactProblem? _problem;
  Widget? _view;
  int _generation = 0;
  late int? _version = widget.snapshot?.version;
  late String? _entry = widget.snapshot?.entry ?? widget.target?.path;
  String? _markdown;
  ArtifactDetail? _detail;
  ArtifactSummary? _listed;
  String get _title => _detail?.title ?? widget.snapshot?.title ?? widget.target!.path.split('/').last;

  String? _variables;

  /// 网页能占的宽度和高度。
  Size _area = Size.zero;
  double _bar = 0;

  /// 网页够长，铺满整个高度，顶栏显示时整体下移。否则排在顶栏下面，顶栏不收起。
  /// 读屏要能随时找到顶栏，也不收起。
  bool get _long => _length.long && !MediaQuery.accessibleNavigationOf(context);
  PageLength _length = PageLength();
  Timer? _gauging;

  /// 网页滚动到哪里。
  double _y = 0;

  /// 用户选了桌面视图。没有产物 ID 的只在这一页有效。
  late bool _wide = switch (widget.snapshot) {
    final snapshot? => widget.view.desktop(widget.computer.host.id, snapshot.id),
    null => false,
  };
  bool get _canWiden => ArtifactSurface.native && !_note && _area.width < desktopWidth;
  bool get _note =>
      _entry?.toLowerCase().endsWith('.md') ??
      widget.computer.artifacts[widget.snapshot?.id]?.kind == ArtifactKind.note;

  @override
  void initState() {
    super.initState();
    if (widget.snapshot != null) widget.computer.addListener(_onComputer);
  }

  /// 开着时来了新版、改了项目或关联了对话，重新取详情。
  void _onComputer() {
    final summary = widget.computer.artifacts[widget.snapshot!.id];
    if (summary == null || identical(summary, _listed)) return;
    _listed = summary;
    if (_detail != null) unawaited(_readDetail());
  }

  Future<void> _readDetail() async {
    try {
      final detail = await getArtifact(widget.computer.client, widget.snapshot!.id);
      if (mounted) setState(() => _detail = detail);
    } on Exception {
      // 取不到时留着原来的，版本号仍按列表提示。
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final variables = widget.snapshot == null ? null : artifactVariables(context.colors, Theme.of(context).brightness);
    final changed = variables != _variables;
    _variables = variables;
    final window = MediaQuery.sizeOf(context);
    final padding = MediaQuery.viewPaddingOf(context);
    final area = Size(window.width - padding.horizontal, window.height - padding.top);
    final bar = ArtifactBar.heightOf(context);
    final resized = area != _area || bar != _bar;
    _area = area;
    _bar = bar;
    if (_generation == 0 || changed && _surface != null) {
      unawaited(_open());
    } else if (_surface case final surface? when surface.desktop != (_wide && _canWiden)) {
      _reload();
    } else if (resized && _markdown != null) {
      _view = _noteView();
    } else if (resized) {
      _gauge();
    }
  }

  void _close() {
    _surface?.dispose();
    _surface = null;
    _view = null;
    _markdown = null;
    _settling?.cancel();
    _reveal.reset();
    _gauging?.cancel();
    _length = PageLength(long: ArtifactSurface.native);
    _y = 0;
  }

  /// 重新加载网页，不重读清单和详情。
  void _reload() {
    _close();
    setState(() => _problem = null);
    unawaited(_showHtml());
  }

  void _scrolled(double y) {
    if (_view == null || _problem != null) return;
    if (_markdown == null) {
      _y = y;
      // 惯性滚动时每次都往后推，停下才量。
      if (!_length.touched) _gauge();
      if (!_long) return;
    } else if (MediaQuery.accessibleNavigationOf(context)) {
      return;
    }
    if (_reveal.scroll(y, _bar)) _revealed();
  }

  void _revealed() {
    setState(() {});
    if (!_reveal.moving) return;
    _settling?.cancel();
    // 笔记的开头本来就留了顶栏的位置，不用移动。
    if (_markdown != null) {
      _reveal.settle(_bar);
      return;
    }
    _settling = Timer(foldTime(context) + const Duration(milliseconds: 80), () {
      if (_reveal.settle(_bar)) _revealed();
    });
  }

  /// 重新判断网页够不够长。默认多等一会儿，双击缩放和点击都可能晚 300 毫秒才生效。
  void _gauge([Duration wait = const Duration(milliseconds: 400)]) {
    if (!ArtifactSurface.native) return;
    _length.restart();
    _gaugeIn(wait);
  }

  void _gaugeIn(Duration wait) {
    _gauging?.cancel();
    late final Timer timer;
    timer = _gauging = Timer(wait, () async {
      final surface = _surface;
      if (surface == null || !_length.pending) return;
      final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
      final content = keyboard ? null : await surface.contentHeight();
      // 等结果时又滚动、按下或换了网页，这次不算。
      if (!mounted || timer != _gauging || surface != _surface) return;
      if (_length.sample(content, _area.height - _bottom, _bar)) {
        setState(() => _length.long ? _reveal.reset(_y, _bar) : _reveal.reset());
      } else if (_length.pending) {
        _gaugeIn(const Duration(milliseconds: 150));
      }
    });
  }

  void _lifted(PointerEvent event) {
    _length.up(event.pointer);
    if (!_length.touched && _surface != null) _gauge();
  }

  /// 脚本可能在加载完以后才填内容，稍后再量两次。
  Future<void> _loaded(ArtifactSurface surface) async {
    for (final wait in const [0, 400, 1200]) {
      await Future<void>.delayed(Duration(milliseconds: wait));
      if (!mounted || surface != _surface) return;
      _gauge(Duration.zero);
    }
  }

  Widget _noteView() {
    final url = safeUrl(_detail!.url ?? '');
    return NoteBody(
      noteContent(_markdown!, _title),
      key: ValueKey(_version),
      inset: EdgeInsets.only(top: _bar, bottom: _bottomInset),
      header: url == null
          ? null
          : Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const LineIcon(LineIcons.linkSimple),
                label: Text(url.host),
                onPressed: () => openUrl(url, Strings.of(context), ScaffoldMessenger.of(context)),
              ),
            ),
    );
  }

  Future<void> _open({bool resetPage = false}) async {
    _close();
    _canvas.clear(reset: resetPage);
    final computer = widget.computer;
    final client = computer.client;
    final generation = ++_generation;
    final snapshot = widget.snapshot;
    setState(() => _problem = snapshot == null ? artifactProblem(computer.status, client) : computer.snapshotProblem);
    if (_problem != null) return;
    if (snapshot != null) {
      try {
        final detail = await getArtifact(client, snapshot.id);
        if (!mounted || generation != _generation) return;
        _detail = detail;
        _listed = computer.artifacts[snapshot.id];
        _version ??= detail.latestVersion;
        _entry ??= detail.entry;
        if (_entry == 'canvas.json' || _entry!.toLowerCase().endsWith('.md')) {
          final file = await readArtifactFile(
            client,
            status: () => computer.status,
            artifactId: snapshot.id,
            artifactVersion: _version,
            path: _entry!,
          );
          if (!mounted || generation != _generation) return;
          if (_entry == 'canvas.json') {
            setState(() => _canvas.load(file.bytes));
            await _showHtml();
            return;
          }
          final markdown = utf8.decode(file.bytes);
          setState(() {
            _markdown = markdown;
            _view = _noteView();
          });
          return;
        }
      } on Exception catch (error) {
        if (mounted && generation == _generation) {
          setState(
            () => _problem = computer.snapshotProblem ?? (error is ArtifactProblem ? error : ArtifactProblem.failed),
          );
        }
        return;
      }
    }
    await _showHtml();
  }

  void _turn(int delta) {
    if (_canvas.move(delta)) _reload();
  }

  Future<void> _showHtml() async {
    final computer = widget.computer;
    final client = computer.client;
    final snapshot = widget.snapshot;
    final entry = artifactPath(_canvas.current?.path ?? _entry ?? '');
    if (entry == null || !isHtmlFile(entry)) {
      setState(() => _problem = ArtifactProblem.failed);
      return;
    }
    // 只清实时目录，历史版本的资源跨页面复用。
    if (widget.session case final session?) clearArtifactFiles(client, session.id);
    final version = _version;
    final desktop = _wide && _canWiden;
    final window = desktop ? _area.width : null;
    late final ArtifactSurface surface;
    void fail(ArtifactProblem reason) {
      if (_surface != surface) return;
      _close();
      setState(() => _problem = reason);
    }

    Future<ArtifactFile> read(String path) async {
      if (_surface != surface) throw ArtifactProblem.failed;
      try {
        if (snapshot != null && computer.snapshotProblem != null) throw computer.snapshotProblem!;
        final file = await readArtifactFile(
          client,
          status: () => computer.status,
          sessionId: widget.session?.id,
          projectId: widget.target?.projectId,
          artifactId: snapshot?.id,
          artifactVersion: version,
          path: path,
        );
        // 原生 WebView 与网页版沙箱共用此回调，文件目录没有主题变量。
        final themed = await themedArtifact(file, _variables);
        return ArtifactSurface.native ? viewportFile(themed, window: window) : themed;
      } on Exception catch (error) {
        if (path == entry) fail(error is ArtifactProblem ? error : ArtifactProblem.failed);
        rethrow;
      }
    }

    surface = _surface = ArtifactSurface(
      newRequestId(),
      entry,
      read,
      () => fail(ArtifactProblem.sandbox),
      desktop: desktop,
      onScroll: (y) {
        if (_surface == surface) _scrolled(y / MediaQuery.devicePixelRatioOf(context));
      },
      onLoaded: () => unawaited(_loaded(surface)),
    );
    try {
      final view = await surface.build();
      if (_surface == surface) setState(() => _view = KeyedSubtree(key: ObjectKey(surface), child: view));
    } on Exception catch (error) {
      fail(error is ArtifactProblem ? error : ArtifactProblem.sandbox);
    }
  }

  Future<void> _edit() async {
    final edit = NoteEdit(widget.computer, _detail!, _version!, _markdown!);
    final reload = await Navigator.push(context, MaterialPageRoute<bool>(builder: (_) => EditNotePage(edit)));
    if (reload != true || !mounted) return;
    // 保存或放弃修改后都重新取最新版，不再沿用打开卡片时的快照。
    await _latest();
  }

  Future<void> _latest() {
    _version = null;
    _entry = null;
    return _open(resetPage: true);
  }

  void _setWide(bool wide) {
    _wide = wide;
    if (_surface != null) {
      _reload();
    } else if (_problem != null) {
      // 可能连清单都没读到，从头来。
      unawaited(_open());
    }
    // 还在读清单时只记住，读完按它加载。
    if (widget.snapshot case final snapshot?) widget.view.setDesktop(widget.computer.host.id, snapshot.id, wide);
  }

  Future<void> _project(ArtifactDetail detail, String? id) async {
    try {
      await widget.computer.writeArtifact(UpdateArtifact(artifactId: detail.id, projectId: Nullable(id)));
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Strings.of(context).changeFailed('$error'))));
      }
    }
  }

  /// 聊天和转换、显示和版本、删除各一组。没取到详情时只有显示这一组。
  void _more() {
    final s = Strings.of(context);
    final computer = widget.computer;
    final detail = _detail;
    final online = computer.snapshotProblem == null;
    final ready =
        detail != null && (_problem == null || _canvas.current != null || _problem == ArtifactProblem.unsupported);
    final latest = newerVersion(_version, computer.artifacts[detail?.id]?.latestVersion, detail?.latestVersion);
    final project = detail == null ? null : computer.projects.where((p) => p.id == detail.projectId).firstOrNull;
    final versions = [...?detail?.versions]..sort((a, b) => b.version.compareTo(a.version));
    final ref = detail == null
        ? null
        : computer.resource('artifact', detail.id, computer.artifacts[detail.id]?.title ?? detail.title);
    final canRevise =
        ref != null && online && computer.artifacts.containsKey(ref.id) && widget.canRevise?.call(ref) == true;
    void convert(String target, String prompt) => Navigator.pop(context, (detail!, (target: target, prompt: prompt)));
    String info(ArtifactVersionInfo v) {
      final date = DateTime.fromMillisecondsSinceEpoch(v.createdAt).toString().substring(0, 16);
      final size = v.totalBytes < 1024 ? '${v.totalBytes} B' : '${(v.totalBytes / 1024).toStringAsFixed(1)} KiB';
      return '$date · ${s.artifactStats(v.fileCount, size)}';
    }

    final display = [
      if (_canWiden)
        SheetItem(
          s.artifactDesktop,
          icon: LineIcons.monitor,
          toggled: _wide,
          divided: ready,
          onTap: () => _setWide(!_wide),
        ),
      SheetItem(s.refresh, icon: LineIcons.arrowClockwise, divided: ready && !_canWiden, onTap: _open),
      if (detail != null) ...[
        SheetItem(
          s.artifactVersions,
          icon: LineIcons.clockCounterClockwise,
          note: ['v$_version', if (latest != null) s.artifactNewer(latest)].join(' · '),
          enabled: online,
          items: [
            for (final v in versions)
              SheetItem(
                'v${v.version}',
                note: info(v),
                checked: _version == v.version,
                onTap: () {
                  final changed = _version != v.version;
                  _entry = v.entry;
                  _version = v.version;
                  _open(resetPage: changed);
                },
              ),
          ],
        ),
        SheetItem(
          s.project,
          icon: LineIcons.folder,
          note: project?.name ?? s.workbenchGlobal,
          enabled: online,
          items: [
            SheetItem(s.workbenchGlobal, checked: detail.projectId == null, onTap: () => _project(detail, null)),
            for (final p in computer.projects.where((p) => p.kind != ProjectKind.scratch))
              SheetItem(p.name, checked: p.id == detail.projectId, onTap: () => _project(detail, p.id)),
          ],
        ),
        if (detail.sourceSessionId case final source?)
          SheetItem(
            s.artifactOrigin,
            icon: LineIcons.chatCircle,
            onTap: () => Navigator.pop(context, (computer, source)),
          ),
        if (detail.sessions.isNotEmpty)
          SheetItem(
            s.noteSessions,
            icon: LineIcons.chats,
            items: [
              for (final ref in detail.sessions)
                SheetItem(
                  ref.title,
                  note: computer.device(ref.deviceId)?.host.name ?? s.otherComputer,
                  enabled: computer.device(ref.deviceId)?.usable == true,
                  onTap: () => Navigator.pop(context, (computer.device(ref.deviceId)!, ref.sessionId)),
                ),
            ],
          ),
      ],
      if (widget.snapshot == null)
        SheetItem(s.artifactSource, icon: LineIcons.code, onTap: () => Navigator.pop(context, true)),
    ];
    showActionSheet(
      context,
      _title,
      [
        if (detail != null && ready) ...[
          if (canRevise)
            SheetItem(s.artifactRevise, icon: LineIcons.chatText, onTap: () => Navigator.pop(context, ref)),
          SheetItem(s.artifactTalk, icon: LineIcons.chatPlus, onTap: () => Navigator.pop(context, (detail, null))),
          SheetItem(
            s.workbenchConvert,
            icon: LineIcons.arrowsLeftRight,
            items: [
              SheetItem(s.noteToTodos, icon: LineIcons.listChecks, onTap: () => convert('todo', s.noteTodosPrompt)),
              if (detail.kind == ArtifactKind.note)
                SheetItem(s.makePage, icon: LineIcons.fileCode, onTap: () => convert('html', s.notePagePrompt)),
              if (detail.kind == ArtifactKind.html)
                SheetItem(s.pageToNote, icon: LineIcons.article, onTap: () => convert('note', s.pageNotePrompt)),
            ],
          ),
          if (_markdown != null) SheetItem(s.noteEdit, icon: LineIcons.pencilSimple, onTap: _edit),
        ],
        ...display,
        if (detail != null)
          SheetItem(
            s.artifactDelete,
            icon: LineIcons.trash,
            divided: true,
            danger: true,
            enabled: online,
            onTap: () => _delete(detail),
          ),
      ],
      detail: detail == null
          ? null
          : [
              computer.host.name,
              project?.name ?? s.noProject,
              artifactKind(s, detail.kind),
              _entry,
            ].nonNulls.join(' · '),
    );
  }

  Future<void> _delete(ArtifactDetail detail) async {
    final s = Strings.of(context);
    final confirmed = await showConfirm(
      context,
      title: s.artifactDelete,
      body: s.artifactDeletePrompt(detail.title),
      action: s.artifactDelete,
      danger: true,
    );
    if (confirmed != true || !mounted) return;
    final computer = widget.computer;
    try {
      await deleteArtifact(computer.client, detail.id);
      computer.applyArtifact(ArtifactUpdated(artifactId: detail.id));
      if (mounted && ModalRoute.isCurrentOf(context) == true) Navigator.pop(context);
    } on Exception catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.changeFailed('$error'))));
    }
  }

  String _failure(Strings strings, ArtifactProblem problem) {
    if (widget.snapshot == null || problem != ArtifactProblem.failed) return artifactMessage(strings, problem);
    if (_entry != 'canvas.json') return strings.artifactMissing;
    return _canvas.current == null ? strings.canvasFailed : strings.noteUnreachable;
  }

  @override
  void dispose() {
    widget.computer.removeListener(_onComputer);
    _close();
    if (widget.session case final session?) clearArtifactFiles(widget.computer.client, session.id);
    super.dispose();
  }

  /// 手势导航只有一条细线，内容铺到它下面。三个按钮的导航栏会挡住点击，留出来。
  double get _bottomInset => MediaQuery.viewPaddingOf(context).bottom;
  double get _bottom => _bottomInset <= 34 ? 0 : _bottomInset;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final computer = widget.computer;
    final view = _problem == null ? _view : null;
    final note = _markdown != null;
    final shown = view == null || !note && !_long || _reveal.shown;
    // 键盘打开时页面已经让开了。
    final bottom = note || MediaQuery.viewInsetsOf(context).bottom > 0 ? 0.0 : _bottom;
    return Scaffold(
      backgroundColor: context.colors['wall.panel'],
      body: SafeArea(
        bottom: false,
        child: ClipRect(
          child: LayoutBuilder(
            builder: (context, box) {
              final height = box.maxHeight - bottom;
              return Stack(
                children: [
                  if (view == null)
                    Positioned.fill(
                      top: _bar,
                      child: Center(
                        child: _problem == null
                            ? const CircularProgressIndicator()
                            : Padding(
                                padding: const EdgeInsets.all(SpaceTokens.space16),
                                child: Text(
                                  _failure(strings, _problem!),
                                  style: context.sizes.body(context.colors.textSecondary),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                      ),
                    )
                  else if (note)
                    Positioned.fill(
                      child: NotificationListener<ScrollUpdateNotification>(
                        onNotification: (event) {
                          if (event.depth == 0 && event.metrics.axis == Axis.vertical) {
                            _scrolled(event.metrics.pixels.clamp(0, event.metrics.maxScrollExtent));
                          }
                          return false;
                        },
                        child: view,
                      ),
                    )
                  else
                    // 只移动不改高度，网页不会重新排版。
                    _Slide(
                      top: _long && !_reveal.docked ? 0 : _bar,
                      height: _long ? height : height - _bar,
                      child: Listener(
                        onPointerDown: (event) => _length.down(event.pointer),
                        onPointerUp: _lifted,
                        onPointerCancel: _lifted,
                        child: view,
                      ),
                    ),
                  _Slide(
                    top: shown ? 0 : -_bar,
                    height: _bar,
                    child: ExcludeSemantics(
                      excluding: !shown,
                      child: ListenableBuilder(
                        listenable: computer,
                        builder: (context, _) => ArtifactBar(
                          _title,
                          version: widget.snapshot == null
                              ? null
                              : _version == null
                              ? ''
                              : 'v$_version',
                          newer: newerVersion(
                            _version,
                            computer.artifacts[widget.snapshot?.id]?.latestVersion,
                            _detail?.latestVersion,
                          ),
                          canvas: _canvas,
                          onLatest: _latest,
                          onTurn: _turn,
                          onMore: _more,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 上下移动一块，高度改变时不加动画。
class _Slide extends StatelessWidget {
  const _Slide({required this.top, required this.height, required this.child});

  final double top;
  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween<double>(end: top),
    duration: foldTime(context),
    curve: foldCurve,
    child: child,
    builder: (_, top, child) => Positioned(left: 0, right: 0, top: top, height: height, child: child!),
  );
}
