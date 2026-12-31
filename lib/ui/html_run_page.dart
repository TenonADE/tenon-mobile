import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/artifact_files.dart';
import '../state/canvas_pager.dart';
import '../state/computer.dart';
import '../state/notes.dart';
import 'action_sheet.dart';
import 'app_shell.dart';
import 'new_task_page.dart';
import 'note_reader.dart';
import 'question_card.dart';
import 'artifact_surface.dart';
import 'artifact_theme.dart';
import 'confirm.dart';
import 'line_icon.dart';
import 'round_button.dart';
import 'section.dart';
import 'session_links.dart';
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

/// 源码按钮返回 true。文件面板本身已经在显示源码，只有从正文进入时才另开面板。
Future<bool?> openHtmlRun(BuildContext context, Computer computer, Session session, PluginArtifactFileLink target) {
  return Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(
      builder: (_) => HtmlRunPage(computer: computer, session: session, target: target),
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
  final action = await Navigator.of(context, rootNavigator: true).push<Object>(
    MaterialPageRoute(
      builder: (_) => HtmlRunPage.artifact(computer: computer, id: id, title: title, version: version, entry: entry),
    ),
  );
  if (!shell.mounted || action == null) return;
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
    required this.computer,
    required Session this.session,
    required PluginArtifactFileLink this.target,
    super.key,
  }) : snapshot = null;

  const HtmlRunPage.artifact({
    required this.computer,
    required String id,
    required String title,
    int? version,
    String? entry,
    super.key,
  }) : session = null,
       target = null,
       snapshot = (id: id, title: title, version: version, entry: entry);

  final Computer computer;
  final Session? session;
  final PluginArtifactFileLink? target;
  final ({String id, String title, int? version, String? entry})? snapshot;

  @override
  State<HtmlRunPage> createState() => _HtmlRunPageState();
}

class _HtmlRunPageState extends State<HtmlRunPage> {
  final _canvas = CanvasPager();
  double _dragStart = 0;
  ArtifactSurface? _surface;
  ArtifactProblem? _problem;
  Widget? _view;
  int _generation = 0;
  late int? _version = widget.snapshot?.version;
  late String? _entry = widget.snapshot?.entry ?? widget.target?.path;
  bool _readingDetails = false;
  String? _markdown;
  ArtifactDetail? _detail;
  String get _title => _detail?.title ?? widget.snapshot?.title ?? widget.target!.path.split('/').last;

  String? _variables;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final variables = widget.snapshot == null ? null : artifactVariables(context.colors, Theme.of(context).brightness);
    final changed = variables != _variables;
    _variables = variables;
    if (_generation == 0 || changed && _surface != null) unawaited(_open());
  }

  void _close() {
    _surface?.dispose();
    _surface = null;
    _view = null;
    _markdown = null;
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
          final url = safeUrl(detail.url ?? '');
          setState(() {
            _markdown = markdown;
            _view = NoteBody(
              noteContent(markdown, _title),
              key: ValueKey(_version),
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
    if (!_canvas.move(delta)) return;
    _close();
    setState(() => _problem = null);
    unawaited(_showHtml());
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
        return await themedArtifact(file, _variables);
      } on Exception catch (error) {
        if (path == entry) fail(error is ArtifactProblem ? error : ArtifactProblem.failed);
        rethrow;
      }
    }

    surface = _surface = ArtifactSurface(newRequestId(), entry, read, () => fail(ArtifactProblem.sandbox));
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
    _version = null;
    _entry = null;
    await _open();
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

  void _convert(ArtifactDetail detail) {
    final s = Strings.of(context);
    void choose(String target, String prompt) => Navigator.pop(context, (detail, (target: target, prompt: prompt)));
    showActionSheet(context, s.workbenchConvert, [
      SheetItem(s.noteToTodos, icon: LineIcons.listChecks, onTap: () => choose('todo', s.noteTodosPrompt)),
      if (detail.kind == ArtifactKind.note)
        SheetItem(s.makePage, icon: LineIcons.fileCode, onTap: () => choose('html', s.notePagePrompt)),
      if (detail.kind == ArtifactKind.html)
        SheetItem(s.pageToNote, icon: LineIcons.article, onTap: () => choose('note', s.pageNotePrompt)),
    ]);
  }

  Future<void> _details() async {
    if (_readingDetails) return;
    final s = Strings.of(context);
    final computer = widget.computer;
    final snapshot = widget.snapshot!;
    final messenger = ScaffoldMessenger.of(context);
    _readingDetails = true;
    try {
      if (computer.snapshotProblem case final problem?) throw problem;
      final detail = await getArtifact(computer.client, snapshot.id);
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      final versions = [...detail.versions]..sort((a, b) => b.version.compareTo(a.version));
      String info(ArtifactVersionInfo v) {
        final date = DateTime.fromMillisecondsSinceEpoch(v.createdAt).toString().substring(0, 16);
        final size = v.totalBytes < 1024 ? '${v.totalBytes} B' : '${(v.totalBytes / 1024).toStringAsFixed(1)} KiB';
        return '$date · ${s.artifactStats(v.fileCount, size)}';
      }

      final project = computer.projects.where((p) => p.id == detail.projectId).firstOrNull;
      await showActionSheet(
        context,
        detail.title,
        [
          SheetItem(
            s.artifactVersions,
            icon: LineIcons.clockCounterClockwise,
            note: 'v${detail.latestVersion}',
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
          if (detail.sourceSessionId case final source?)
            SheetItem(
              s.artifactOrigin,
              icon: LineIcons.chatCircle,
              onTap: () => Navigator.pop(context, (computer, source)),
            ),
          SheetItem(
            s.project,
            icon: LineIcons.caretRight,
            note: project?.name ?? s.workbenchGlobal,
            items: [
              SheetItem(s.workbenchGlobal, checked: detail.projectId == null, onTap: () => _project(detail, null)),
              for (final p in computer.projects.where((p) => p.kind != ProjectKind.scratch))
                SheetItem(p.name, checked: p.id == detail.projectId, onTap: () => _project(detail, p.id)),
            ],
          ),
          if (detail.sessions.isNotEmpty)
            SheetItem(
              s.noteSessions,
              icon: LineIcons.chatCircle,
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
          SheetItem(s.artifactDelete, icon: LineIcons.trash, divided: true, onTap: () => _delete(detail)),
        ],
        detail: [
          computer.host.name,
          project?.name ?? s.noProject,
          artifactKind(s, detail.kind),
          _entry,
        ].nonNulls.join(' · '),
      );
    } on Exception catch (error) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(error is ArtifactProblem ? artifactMessage(s, error) : s.artifactMissing)),
        );
      }
    } finally {
      _readingDetails = false;
    }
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

  Widget _canvasBar(Strings strings, CanvasPage page) {
    final many = _canvas.count > 1;
    final sizes = context.sizes;
    final colors = context.colors;
    // 横滑只在标题栏翻页，正文手势留给 WebView 或沙箱 iframe。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: (event) => _dragStart = event.globalPosition.dx,
      onHorizontalDragEnd: (event) {
        final distance = event.globalPosition.dx - _dragStart;
        final speed = event.primaryVelocity ?? 0;
        if (speed.abs() > 300) {
          _turn(speed < 0 ? 1 : -1);
        } else if (distance.abs() >= sizes.button) {
          _turn(distance < 0 ? 1 : -1);
        }
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: sizes.button),
        child: Row(
          children: [
            if (many)
              RoundButton(
                LineIcons.caretLeft,
                label: strings.canvasPrevious,
                plain: true,
                onPressed: _canvas.hasPrevious ? () => _turn(-1) : null,
              ),
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: SpaceTokens.space8,
                children: [
                  Flexible(
                    child: Text(
                      page.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sizes.ui(colors.textPrimary),
                    ),
                  ),
                  Text('${_canvas.number}/${_canvas.count}', style: sizes.meta(colors.textSecondary)),
                ],
              ),
            ),
            if (many)
              RoundButton(
                LineIcons.caretRight,
                label: strings.canvasNext,
                plain: true,
                onPressed: _canvas.hasNext ? () => _turn(1) : null,
              ),
          ],
        ),
      ),
    );
  }

  String _failure(Strings strings, ArtifactProblem problem) {
    if (widget.snapshot == null || problem != ArtifactProblem.failed) return artifactMessage(strings, problem);
    if (_entry != 'canvas.json') return strings.artifactMissing;
    return _canvas.current == null ? strings.canvasFailed : strings.noteUnreachable;
  }

  @override
  void dispose() {
    _close();
    if (widget.session case final session?) clearArtifactFiles(widget.computer.client, session.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      backgroundColor: context.colors['wall.panel'],
      body: SafeArea(
        child: Column(
          children: [
            PageBar(
              _title,
              flat: true,
              onBack: () => Navigator.pop(context),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_markdown != null)
                    RoundButton(LineIcons.pencilSimple, label: strings.noteEdit, plain: true, onPressed: _edit)
                  else
                    RoundButton(LineIcons.arrowClockwise, label: strings.refresh, plain: true, onPressed: _open),
                  if (widget.snapshot != null)
                    TextButton.icon(
                      onPressed: _details,
                      icon: LineIcon(LineIcons.caretDown, size: context.sizes.icon),
                      label: Text(
                        _version == null ? strings.artifactDetails : 'v$_version',
                        style: context.sizes.ui(context.colors.link),
                      ),
                    )
                  else
                    RoundButton(
                      LineIcons.code,
                      label: strings.artifactSource,
                      plain: true,
                      onPressed: () => Navigator.pop(context, true),
                    ),
                ],
              ),
            ),
            if (_canvas.current case final page?) _canvasBar(strings, page),
            Divider(height: 1, thickness: 1, color: context.colors['wall.line']),
            Expanded(
              child: _problem == null
                  ? _view ?? const Center(child: CircularProgressIndicator())
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.all(SpaceTokens.space16),
                        child: Text(
                          _failure(strings, _problem!),
                          style: context.sizes.body(context.colors.textSecondary),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
            ),
            if (_detail case final detail?
                when _view != null || _canvas.current != null || _problem == ArtifactProblem.unsupported)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      icon: const LineIcon(LineIcons.chatCircle),
                      label: Text(strings.noteTalk),
                      onPressed: () => Navigator.pop(context, (detail, null)),
                    ),
                    TextButton.icon(
                      icon: const LineIcon(LineIcons.arrowsLeftRight),
                      onPressed: () => _convert(detail),
                      label: Text(strings.workbenchConvert),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
