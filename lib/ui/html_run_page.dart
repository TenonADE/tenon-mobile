import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/artifact_files.dart';
import '../state/computer.dart';
import 'action_sheet.dart';
import 'artifact_surface.dart';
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
}) async {
  final source = await Navigator.of(context, rootNavigator: true).push<String>(
    MaterialPageRoute(
      builder: (_) => HtmlRunPage.artifact(computer: computer, id: id, title: title, version: version, entry: entry),
    ),
  );
  if (source != null && context.mounted) {
    await SessionLink.open(context, computer, source, computer.find(source, on: computer)?.session);
  }
}

String artifactKind(Strings s, ArtifactKind kind) => kind == ArtifactKind.canvas ? s.artifactCanvas : s.artifactPage;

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
  ArtifactSurface? _surface;
  ArtifactProblem? _problem;
  Widget? _view;
  int _generation = 0;
  late int? _version = widget.snapshot?.version;
  late String? _entry = widget.snapshot?.entry ?? widget.target?.path;
  bool _readingDetails = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  void _close() {
    _surface?.dispose();
    _surface = null;
    _view = null;
  }

  Future<void> _open() async {
    _close();
    final computer = widget.computer;
    final client = computer.client;
    final generation = ++_generation;
    final snapshot = widget.snapshot;
    setState(() => _problem = snapshot == null ? artifactProblem(computer.status, client) : computer.snapshotProblem);
    if (_problem != null) return;
    if (snapshot != null && _version == null) {
      try {
        final detail = await getArtifact(client, snapshot.id);
        if (!mounted || generation != _generation) return;
        _version = detail.latestVersion;
        _entry = detail.entry;
      } on Exception {
        if (mounted && generation == _generation) setState(() => _problem = ArtifactProblem.failed);
        return;
      }
    }
    final entry = artifactPath(_entry ?? '');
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
        return await readArtifactFile(
          client,
          status: () => computer.status,
          sessionId: widget.session?.id,
          projectId: widget.target?.projectId,
          artifactId: snapshot?.id,
          artifactVersion: version,
          path: path,
        );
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
                    _entry = v.entry;
                    _version = v.version;
                    _open();
                  },
                ),
            ],
          ),
          if (detail.sourceSessionId case final source?)
            SheetItem(s.artifactOrigin, icon: LineIcons.chatCircle, onTap: () => Navigator.pop(context, source)),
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
              widget.snapshot?.title ?? widget.target!.path.split('/').last,
              flat: true,
              onBack: () => Navigator.pop(context),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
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
            Divider(height: 1, thickness: 1, color: context.colors['wall.line']),
            Expanded(
              child: _problem == null
                  ? _view ?? const Center(child: CircularProgressIndicator())
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.all(SpaceTokens.space16),
                        child: Text(
                          widget.snapshot != null && _problem == ArtifactProblem.failed
                              ? strings.artifactMissing
                              : artifactMessage(strings, _problem!),
                          style: context.sizes.body(context.colors.textSecondary),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
