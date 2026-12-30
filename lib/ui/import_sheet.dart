import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import 'action_sheet.dart';
import 'choose.dart';
import 'harness_mark.dart';
import 'line_icon.dart';
import 'session_page.dart';
import 'tall_row.dart';
import 'theme.dart';
import 'tokens.gen.dart';

String? importProblem(Strings strings, Computer computer) {
  if (computer.status != ConnectionStatus.open) return strings.delegationOffline;
  if (computer.client.ordinary) return strings.importOrdinary;
  if (!computer.client.supports((features) => features.sessionImport)) return strings.importOutdated;
  return null;
}

/// 始终使用长按时的电脑和代表项目。worktree 的归属和去重由那台电脑判断。
Future<void> showImportSheet(BuildContext context, Computer computer, Project project) async {
  final session = await showModalBottomSheet<Session>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.85,
        child: ListenableBuilder(
          listenable: computer,
          builder: (context, _) {
            final strings = Strings.of(context);
            final problem = importProblem(strings, computer);
            if (problem != null) return Center(child: Text(problem));
            if (!computer.projects.any(
              (p) => p.id == project.id && p.kind != ProjectKind.scratch && p.path == project.path,
            )) {
              return Center(child: Text(strings.importProjectGone));
            }
            return _ImportSheet(computer, project.id);
          },
        ),
      ),
    ),
  );
  if (session != null && context.mounted) SessionPage.open(context, computer, session);
}

class _ImportSheet extends StatefulWidget {
  const _ImportSheet(this.computer, this.projectId);

  final Computer computer;
  final String projectId;

  @override
  State<_ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends State<_ImportSheet> {
  late final _listing = widget.computer.client.request<ListImportableSessionsResult>(
    ListImportableSessions(projectId: widget.projectId),
  );
  final _query = TextEditingController();
  String? _runtimeId;
  ImportableSession? _busy;
  (ImportableSession, String)? _failure;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _pick(ImportableSession row) async {
    if (_busy != null || !ModalRoute.of(context)!.isCurrent) return;
    setState(() {
      _busy = row;
      _failure = null;
    });
    try {
      final session = await widget.computer.client.request<Session>(
        ImportSession(projectId: widget.projectId, runtimeId: row.runtimeId, nativeSessionId: row.nativeSessionId),
      );
      // 弹层可能已经关掉，甚至又打开了同一个项目。
      if (mounted && ModalRoute.of(context)!.isCurrent) Navigator.pop(context, session);
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = null;
        _failure = (row, '$error');
      });
    }
  }

  String _agent(String id) => capitalize(widget.computer.harnesses[id] ?? id);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _listing,
    builder: (context, snapshot) {
      final strings = Strings.of(context);
      final sizes = context.sizes;
      final colors = context.colors;
      final sessions = snapshot.data?.sessions ?? const <ImportableSession>[];
      final ids = sessions.map((row) => row.runtimeId).toSet();
      String label(String id) {
        final name = _agent(id);
        if (!ids.any((other) => other != id && _agent(other) == name)) return name;
        final account = widget.computer.runtimeById(id)?.accountId ?? id;
        return '$name · $account';
      }

      final words = _query.text.toLowerCase().split(RegExp(r'\s+'));
      final rows = sessions
          .where(
            (row) =>
                (_runtimeId == null || _runtimeId == row.runtimeId) && words.every(row.title.toLowerCase().contains),
          )
          .toList();
      final missing = snapshot.data?.failedRuntimeIds.map(_agent).toSet() ?? {};
      final hint = snapshot.hasError
          ? strings.importLoadFailed
          : !snapshot.hasData
          ? strings.importLoading
          : sessions.isEmpty
          ? strings.importEmpty
          : rows.isEmpty
          ? strings.nothingFound
          : null;
      final now = DateTime.now();
      return SafeArea(
        child: ListView.builder(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: rows.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.all(SpaceTokens.space16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: SpaceTokens.space8,
                  children: [
                    Text(strings.importTitle, style: sizes.title(colors.textPrimary)),
                    Text(strings.importReminder, style: sizes.meta(colors.textSecondary)),
                    TextField(
                      enabled: _busy == null,
                      style: sizes.input(sizes.ui(colors.textPrimary)),
                      decoration: colors.inputDecoration(hint: strings.importSearch, fill: colors.popoverInput),
                      controller: _query,
                      onChanged: (_) => setState(() {}),
                    ),
                    if (ids.length > 1)
                      TextButton.icon(
                        icon: const LineIcon(LineIcons.caretDown),
                        label: Text(_runtimeId == null ? strings.importAll : label(_runtimeId!)),
                        onPressed: _busy != null
                            ? null
                            : () => showActionSheet(context, strings.importFilter, [
                                for (final id in [null, ...ids])
                                  SheetItem(
                                    id == null ? strings.importAll : label(id),
                                    checked: id == _runtimeId,
                                    onTap: () {
                                      if (mounted) setState(() => _runtimeId = id);
                                    },
                                  ),
                              ]),
                      ),
                    if (hint != null) Text(hint, style: sizes.ui(colors.textSecondary)),
                    if (missing.isNotEmpty)
                      Text(
                        strings.importMissing(missing.join(strings.listSeparator)),
                        style: sizes.meta(colors.textSecondary),
                      ),
                  ],
                ),
              );
            }
            final row = rows[index - 1];
            final detail = [
              label(row.runtimeId),
              if (row.worktree) ...[row.cwd.split(RegExp(r'[/\\]')).last, ?row.branch],
            ].join(' · ');
            return TallRow(
              x: SpaceTokens.space16,
              avatar: HarnessMark(_agent(row.runtimeId), size: sizes.iconToolbar),
              name: row.title,
              emphasized: false,
              time: _busy == row ? strings.importBusy : shortAgo(row.updatedAt, now),
              below: _failure?.$1 == row
                  ? Text(strings.importFailed(_failure!.$2), style: sizes.meta(colors.error), maxLines: 2)
                  : Text(detail),
              onTap: _busy == null ? () => _pick(row) : null,
            );
          },
        ),
      );
    },
  );
}
