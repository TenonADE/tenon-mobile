import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/artifact_files.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/todos.dart';
import 'card.dart';
import 'html_run_page.dart';
import 'line_icon.dart';
import 'note_reader.dart';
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
        !computer.artifacts.containsKey(id);
    final enabled = problem == null && !deleted;
    return CardBox(
      child: InkWell(
        onTap: enabled ? () => openArtifact(context, computer, id, title, version: version, entry: entry) : null,
        child: Padding(
          padding: const EdgeInsets.all(SpaceTokens.space12),
          child: Row(
            spacing: SpaceTokens.space12,
            children: [
              LineIcon(artifactIcon(kind), size: sizes.iconToolbar, color: colors.textSecondary),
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
                        if (problem != null)
                          problem == ArtifactProblem.outdated
                              ? s.resourceUpgrade(computer.host.name)
                              : artifactMessage(s, problem),
                        if (deleted) s.workbenchDeleted,
                      ].join(' · '),
                      style: sizes.meta(colors.textSecondary),
                      maxLines: problem == null ? 2 : null,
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

class ArtifactTile extends StatelessWidget {
  const ArtifactTile(this.computers, this.computer, this.artifact, {this.pending, this.filter, super.key});
  final Computers computers;
  final Computer? computer;
  final ArtifactSummary artifact;
  final PendingNote? pending;
  final String? filter;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = context.colors;
    final c = computer;
    final item = pending;
    final project = c == null ? null : projectOf(c, artifact.projectId);
    final problem = c?.snapshotProblem;
    final meta = [
      artifactKind(s, artifact.kind),
      if (item != null) s.todoQueued else 'v${artifact.latestVersion}',
      if (computers.all.length > 1 && c != null) c.host.name,
      if (item == null && problem != null) artifactMessage(s, problem),
    ];
    return CardBox(
      child: InkWell(
        onTap: item != null
            ? () => showPendingNote(context, computers, c, item)
            : c == null || problem != null
            ? null
            : () => openArtifact(context, c, artifact.id, artifact.title, filter: filter),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Row(
                spacing: 8,
                children: [
                  LineIcon(artifactIcon(artifact.kind), color: colors.link),
                  Expanded(
                    child: Text(
                      meta.join(' · '),
                      style: context.sizes.meta(item == null ? colors.textSecondary : colors.waiting),
                    ),
                  ),
                  if (project != null) ProjectFace(project, size: 18, image: c!.imageOf(project)),
                ],
              ),
              Text(
                artifact.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
              ),
              if (artifact.summary case final summary? when summary.isNotEmpty)
                Text(
                  summary,
                  maxLines: 4,
                  overflow: TextOverflow.fade,
                  style: context.sizes.meta(colors.textSecondary),
                ),
              if (artifact.url case final url?)
                Text(
                  Uri.tryParse(url)?.host ?? url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.sizes.meta(colors.textTertiary),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
