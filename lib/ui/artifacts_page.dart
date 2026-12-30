import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/todos.dart';
import 'card.dart';
import 'html_run_page.dart';
import 'line_icon.dart';
import 'project_face.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 列表和消息流只显示原生行，点击后才创建隔离的页面。
class ArtifactRow extends StatelessWidget {
  const ArtifactRow(
    this.computer, {
    required this.id,
    required this.title,
    required this.entry,
    required this.version,
    required this.kind,
    required this.detail,
    super.key,
  });
  final Computer computer;
  final String id;
  final String title;
  final String entry;
  final int version;
  final ArtifactKind kind;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sizes = context.sizes;
    final s = Strings.of(context);
    final problem = computer.snapshotProblem;
    final deleted =
        problem == null &&
        !computer.loadingArtifacts &&
        !computer.artifactsFailed &&
        !computer.artifacts.any((a) => a.id == id);
    final enabled = problem == null && !deleted;
    return CardBox(
      child: InkWell(
        onTap: enabled ? () => openArtifact(context, computer, id, title, version: version, entry: entry) : null,
        child: Padding(
          padding: const EdgeInsets.all(SpaceTokens.space12),
          child: Row(
            spacing: SpaceTokens.space12,
            children: [
              LineIcon(LineIcons.cube, size: sizes.iconToolbar, color: colors.textSecondary),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                    ),
                    Text(
                      [
                        artifactKind(s, kind),
                        detail,
                        'v$version',
                        if (problem != null) artifactMessage(s, problem),
                        if (deleted) s.workbenchDeleted,
                      ].join(' · '),
                      style: sizes.meta(colors.textSecondary),
                      maxLines: problem == null ? 1 : null,
                      overflow: problem == null ? TextOverflow.ellipsis : null,
                    ),
                  ],
                ),
              ),
              if (enabled) LineIcon(LineIcons.caretRight, size: sizes.icon, color: colors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// 工作台只展示版本信息，打开时再读取产物文件。
class ArtifactTile extends StatelessWidget {
  const ArtifactTile(this.computer, this.artifact, {super.key});
  final Computer computer;
  final ArtifactSummary artifact;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = context.colors;
    final p = projectOf(computer, artifact.projectId);
    final problem = computer.snapshotProblem;
    return CardBox(
      child: InkWell(
        onTap: problem == null
            ? () => openArtifact(
                context,
                computer,
                artifact.id,
                artifact.title,
                version: artifact.latestVersion,
                entry: artifact.entry,
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 94,
              color: colors.field,
              alignment: Alignment.center,
              child: LineIcon(
                artifact.kind == ArtifactKind.html ? LineIcons.fileCode : LineIcons.stack,
                size: context.sizes.iconToolbar * 2,
                color: colors.textTertiary,
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Text(artifact.title, style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: Text(
                          problem == null
                              ? '${artifactKind(s, artifact.kind)} · ${s.workbenchVersion(artifact.latestVersion)}'
                              : artifactMessage(s, problem),
                          style: context.sizes.meta(colors.textSecondary),
                        ),
                      ),
                      if (p != null) ProjectFace(p, size: 18, image: computer.imageOf(p)),
                    ],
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
