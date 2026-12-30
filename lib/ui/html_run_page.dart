import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/artifact_files.dart';
import '../state/computer.dart';
import 'artifact_surface.dart';
import 'line_icon.dart';
import 'round_button.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

String artifactMessage(Strings strings, ArtifactProblem problem) => switch (problem) {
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

class HtmlRunPage extends StatefulWidget {
  const HtmlRunPage({required this.computer, required this.session, required this.target, super.key});

  final Computer computer;
  final Session session;
  final PluginArtifactFileLink target;

  @override
  State<HtmlRunPage> createState() => _HtmlRunPageState();
}

class _HtmlRunPageState extends State<HtmlRunPage> {
  ArtifactSurface? _surface;
  ArtifactProblem? _problem;
  Widget? _view;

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
    final entry = artifactPath(widget.target.path);
    setState(() {
      _problem = entry == null || !isHtmlFile(entry)
          ? ArtifactProblem.failed
          : artifactProblem(computer.status, client);
    });
    if (_problem != null || entry == null) return;

    // file 是实时目录，每次打开（包括刷新）都要重新读取入口和资源。
    clearArtifactFiles(client, widget.session.id);
    late final ArtifactSurface surface;
    void fail(ArtifactProblem reason) {
      if (_surface != surface) return;
      _close();
      setState(() => _problem = reason);
    }

    Future<ArtifactFile> read(String path) async {
      if (_surface != surface) throw ArtifactProblem.failed;
      try {
        return await readArtifactFile(
          client,
          status: () => computer.status,
          sessionId: widget.session.id,
          projectId: widget.target.projectId,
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

  @override
  void dispose() {
    _close();
    clearArtifactFiles(widget.computer.client, widget.session.id);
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
              widget.target.path.split('/').last,
              flat: true,
              onBack: () => Navigator.pop(context),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RoundButton(LineIcons.arrowClockwise, label: strings.refresh, plain: true, onPressed: _open),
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
                          artifactMessage(strings, _problem!),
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
