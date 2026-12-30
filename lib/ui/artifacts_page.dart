import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import 'action_sheet.dart';
import 'card.dart';
import 'html_run_page.dart';
import 'line_icon.dart';
import 'round_button.dart';
import 'section.dart';
import 'tall_row.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 来源项目只在所属电脑上唯一。无项目的产物也可单独筛选。
typedef _Project = (Computer, String?);

String _projectName(Strings s, _Project project) {
  final (computer, id) = project;
  final source = computer.projects.where((p) => p.id == id).firstOrNull;
  return source == null || source.kind == ProjectKind.scratch ? s.noProject : source.name;
}

class ArtifactsPage extends StatefulWidget {
  const ArtifactsPage(this.computers, {super.key});
  final Computers computers;

  @override
  State<ArtifactsPage> createState() => _ArtifactsPageState();
}

class _ArtifactsPageState extends State<ArtifactsPage> {
  Computer? _computer;
  _Project? _project;
  String _query = '';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.computers,
    builder: (context, _) {
      final s = Strings.of(context);
      final colors = context.colors;
      final hosts = widget.computers.shown.where((c) => c.artifactsEnabled).toList();
      final selected = hosts.contains(_computer) ? _computer : null;
      final included = selected == null ? hosts : [selected];
      final projects = {
        for (final c in included)
          for (final a in c.artifacts) (c, a.projectId),
      };
      final project = projects.contains(_project) ? _project : null;
      final rows = [
        for (final c in included)
          for (final a in c.artifacts)
            if ((project == null || project == (c, a.projectId)) && a.title.toLowerCase().contains(_query)) (c, a),
      ]..sort((a, b) => b.$2.updatedAt.compareTo(a.$2.updatedAt));
      final busy = included.any((c) => c.loadingArtifacts);
      final now = DateTime.now();
      return Scaffold(
        body: PageArea(
          child: Column(
            children: [
              PageBar(
                s.artifacts,
                trailing: RoundButton(
                  LineIcons.arrowClockwise,
                  label: s.refresh,
                  onPressed: busy || included.isEmpty
                      ? null
                      : () {
                          for (final c in included) {
                            c.refreshArtifacts();
                          }
                        },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16),
                child: TextField(
                  style: context.sizes.input(context.sizes.ui(colors.textPrimary)),
                  decoration: colors
                      .inputDecoration(hint: s.artifactSearch, fill: colors.panelInput, radius: TenonRadius.full)
                      .copyWith(
                        prefixIcon: LineIcon(
                          LineIcons.magnifyingGlass,
                          size: context.sizes.icon,
                          color: colors.textSecondary,
                        ),
                      ),
                  onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16),
                child: Row(
                  children: [
                    _filter(selected?.host.name ?? s.allComputers, s.computer, [
                      SheetItem(s.allComputers, checked: selected == null, onTap: () => _select(null)),
                      for (final c in hosts) SheetItem(c.host.name, checked: selected == c, onTap: () => _select(c)),
                    ]),
                    _filter(project == null ? s.artifactAllProjects : _projectName(s, project), s.project, [
                      SheetItem(
                        s.artifactAllProjects,
                        checked: project == null,
                        onTap: () => setState(() => _project = null),
                      ),
                      for (final p in projects)
                        SheetItem(
                          _projectName(s, p),
                          note: p.$1.host.name,
                          checked: p == project,
                          onTap: () => setState(() => _project = p),
                        ),
                    ]),
                  ],
                ),
              ),
              for (final c in included)
                if (c.artifactsFailed)
                  TextButton(
                    onPressed: c.refreshArtifacts,
                    child: Text(
                      '${s.artifactLoadFailed(c.host.name)} · ${s.retry}',
                      style: context.sizes.meta(colors.error),
                    ),
                  ),
              if (busy) LinearProgressIndicator(color: colors.accent),
              Expanded(
                child: rows.isEmpty
                    ? Center(
                        child: Text(
                          busy
                              ? s.lookupBusy
                              : _query.isEmpty
                              ? s.artifactEmpty
                              : s.searchNothing,
                          style: context.sizes.ui(colors.textSecondary),
                        ),
                      )
                    : ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          SpaceTokens.space16,
                          SpaceTokens.space4,
                          SpaceTokens.space16,
                          MediaQuery.paddingOf(context).bottom + SpaceTokens.space16,
                        ),
                        itemCount: rows.length,
                        separatorBuilder: (_, _) => const SizedBox(height: SpaceTokens.space8),
                        itemBuilder: (_, index) {
                          final (c, a) = rows[index];
                          final location = [c.host.name, _projectName(s, (c, a.projectId)), shortAgo(a.updatedAt, now)];
                          return ArtifactRow(
                            c,
                            id: a.id,
                            title: a.title,
                            entry: a.entry,
                            version: a.latestVersion,
                            kind: a.kind,
                            detail: location.join(' · '),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );

  void _select(Computer? computer) => setState(() {
    _computer = computer;
    _project = null;
  });

  Widget _filter(String label, String title, List<SheetItem> items) => Expanded(
    child: TextButton(
      onPressed: () => showActionSheet(context, title, items),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.sizes.ui(context.colors.link),
            ),
          ),
          LineIcon(LineIcons.caretDown, size: context.sizes.icon, color: context.colors.link),
        ],
      ),
    ),
  );
}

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
    return CardBox(
      child: InkWell(
        onTap: problem == null
            ? () => openArtifact(context, computer, id, title, version: version, entry: entry)
            : null,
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
                      problem == null ? '${artifactKind(s, kind)} · $detail · v$version' : artifactMessage(s, problem),
                      style: sizes.meta(colors.textSecondary),
                      maxLines: problem == null ? 1 : null,
                      overflow: problem == null ? TextOverflow.ellipsis : null,
                    ),
                  ],
                ),
              ),
              if (problem == null) LineIcon(LineIcons.caretRight, size: sizes.icon, color: colors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
