import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import 'files_page.dart';
import 'fold.dart';
import 'git_page.dart';
import 'line_icon.dart';
import 'request_rows.dart';
import 'step_rows.dart';
import 'theme.dart';
import 'timeline_view.dart';
import 'tokens.gen.dart';

/// 同一路径的补丁按发生顺序展开，文件按增删总数排序，同数保留首次出现顺序。
Map<String, List<DiffContent>> fileChanges(Iterable<DiffContent> diffs) {
  final files = <String, List<DiffContent>>{};
  final totals = <String, int>{};
  for (final diff in diffs) {
    (files[diff.path] ??= []).add(diff);
    totals[diff.path] = (totals[diff.path] ?? 0) + diff.additions + diff.deletions;
  }
  final order = files.keys.indexed.toList()
    ..sort((a, b) {
      final byLines = totals[b.$2]!.compareTo(totals[a.$2]!);
      return byLines == 0 ? a.$1.compareTo(b.$1) : byLines;
    });

  return {for (final (_, path) in order) path: files[path]!};
}

class ChangesCard extends StatelessWidget {
  const ChangesCard(this.turnId, this.diffs, {super.key});

  final String turnId;
  final List<DiffContent> diffs;
  static const _preview = 3;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final sizes = context.sizes;
    final colors = context.colors;
    final view = context.findAncestorStateOfType<TimelineViewState>()!;
    final directory = RequestScope.of(context).directory;
    final id = 'changes:$turnId';
    final all = view.isOpen(id);
    final files = fileChanges(diffs);

    Widget file(String path) {
      final key = '$id/file:$path';
      final patches = files[path]!;
      final open = view.isOpen(key);
      final tool = view.widget.timeline.toolFor(patches.last);
      return Column(
        key: ValueKey(path),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FoldRow(
            id: key,
            leading: LineIcon(LineIcons.fileText, size: sizes.icon, color: colors.textTertiary),
            title: Text(displayPath(path, directory), style: sizes.code(colors.textBody)),
            trailing: [
              DiffCount(patches),
              if (tool?.kind != ToolKind.delete)
                ?fileButton(context, path, line: tool?.locations.where((l) => l.path == path).firstOrNull?.line),
            ],
          ),
          Fold(
            open: open,
            builder: (context) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final patch in patches) DiffView(patch, header: false), ?gitButton(context, path)],
            ),
          ),
        ],
      );
    }

    return Material(
      color: colors.field,
      borderRadius: TenonRadius.md,
      child: Padding(
        padding: const EdgeInsets.all(SpaceTokens.space8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: SpaceTokens.space8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(strings.filesChanged(files.length), style: sizes.ui(colors.textPrimary, weight: FontWeight.w600)),
                DiffCount(diffs),
              ],
            ),
            for (final path in files.keys.take(_preview)) file(path),
            if (files.length > _preview)
              FoldRow(
                id: id,
                title: Text(
                  all ? strings.showLess : strings.showMoreFiles(files.length - _preview),
                  style: sizes.meta(colors.textSecondary),
                ),
              ),
            Fold(
              open: all,
              builder: (_) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final path in files.keys.skip(_preview)) file(path)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
