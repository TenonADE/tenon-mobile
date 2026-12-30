import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import 'line_icon.dart';
import 'theme.dart';

String? worktreeFailure(Strings s, ProtocolError error) => switch (error) {
  CommandError(code: 'InvalidBranchName') => s.worktreeInvalid,
  CommandError(code: 'BranchExists') => s.worktreeExists,
  CommandError(code: 'InvalidBaseRef' || 'RemoteBranchMissing') => s.worktreeMissing,
  CommandError(code: 'WorktreeEmpty') => s.worktreeEmpty,
  CommandError(code: 'PeerUnsupported', message: 'sessionWorktree') ||
  CommandError(code: 'WorkspaceUnavailable') => s.worktreeUnavailable,
  _ => null,
};

/// 返回 null 表示取消，保存关闭的开关时返回 Nullable(null)。
Future<Nullable<SessionWorktreeOptions>?> showWorktreeSheet(
  BuildContext context,
  Computer computer,
  Project project,
  SessionWorktreeOptions? initial,
) => showModalBottomSheet<Nullable<SessionWorktreeOptions>>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (_) => _WorktreeSheet(computer, project, initial),
);

class _WorktreeSheet extends StatefulWidget {
  const _WorktreeSheet(this.computer, this.project, this.initial);
  final Computer computer;
  final Project project;
  final SessionWorktreeOptions? initial;

  @override
  State<_WorktreeSheet> createState() => _WorktreeSheetState();
}

class _WorktreeSheetState extends State<_WorktreeSheet> {
  late bool enabled = widget.initial != null;
  late String? base = widget.initial?.baseBranch;
  late final name = TextEditingController(text: widget.initial?.branchName);
  late Future<ListWorktreeBranchesResult> branches = _load();

  Future<ListWorktreeBranchesResult> _load() =>
      widget.computer.client.request<ListWorktreeBranchesResult>(ListWorktreeBranches(projectId: widget.project.id));

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.project.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: sizes.title(colors.textPrimary),
              ),
              const SizedBox(height: 8),
              Row(
                spacing: 10,
                children: [
                  LineIcon(LineIcons.folders, size: sizes.icon),
                  Expanded(child: Text(strings.worktreeCreate, style: sizes.ui(colors.textPrimary))),
                  Semantics(
                    label: strings.worktreeCreate,
                    child: Switch(value: enabled, onChanged: (on) => setState(() => enabled = on)),
                  ),
                ],
              ),
              if (enabled)
                FutureBuilder(
                  future: branches,
                  builder: (context, snapshot) {
                    if (snapshot.error case final error?) {
                      final text = error is RequestFailed ? worktreeFailure(strings, error.error) : null;
                      return Column(
                        children: [
                          Text(text ?? strings.worktreeUnavailable, style: sizes.ui(colors.error)),
                          TextButton(onPressed: () => setState(() => branches = _load()), child: Text(strings.retry)),
                        ],
                      );
                    }
                    final data = snapshot.data;
                    if (data == null) return const Center(child: CircularProgressIndicator());
                    final selected = base ?? data.current;
                    final missing = selected != null && !data.branches.contains(selected);
                    final branch = name.text.trim();
                    final exists = data.branches.contains(branch);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          spacing: 10,
                          children: [
                            LineIcon(LineIcons.gitBranch, size: sizes.icon),
                            Text(strings.worktreeBase, style: sizes.ui(colors.textBody)),
                            Expanded(
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  isExpanded: true,
                                  value: missing ? null : selected ?? '',
                                  hint: Text(selected ?? strings.worktreeCurrent, overflow: TextOverflow.ellipsis),
                                  icon: LineIcon(LineIcons.caretDown, size: sizes.icon, color: colors.textSecondary),
                                  style: DefaultTextStyle.of(context).style.merge(sizes.ui(colors.textPrimary)),
                                  dropdownColor: colors['surface.popover'],
                                  items: [
                                    if (data.current == null)
                                      DropdownMenuItem(value: '', child: Text(strings.worktreeCurrent)),
                                    for (final item in data.branches)
                                      DropdownMenuItem(
                                        value: item,
                                        child: Text(item, overflow: TextOverflow.ellipsis),
                                      ),
                                  ],
                                  onChanged: (value) => setState(() => base = value == '' ? null : value),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (missing) Text(strings.worktreeMissing, style: sizes.meta(colors.error)),
                        const SizedBox(height: 8),
                        Text(strings.worktreeName, style: sizes.ui(colors.textBody)),
                        const SizedBox(height: 6),
                        TextField(
                          controller: name,
                          autocorrect: false,
                          enableSuggestions: false,
                          style: sizes.input(sizes.ui(colors.textPrimary)),
                          decoration: InputDecoration(
                            hintText: strings.worktreeHint,
                            errorText: exists ? strings.worktreeExists : null,
                            errorMaxLines: 3,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 8),
                        Text(strings.worktreeNote, style: sizes.meta(colors.textSecondary)),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: missing || exists
                              ? null
                              : () => Navigator.pop(
                                  context,
                                  Nullable<SessionWorktreeOptions>(
                                    SessionWorktreeOptions(
                                      baseBranch: selected,
                                      branchName: branch.isEmpty ? null : branch,
                                    ),
                                  ),
                                ),
                          child: Text(strings.save),
                        ),
                      ],
                    );
                  },
                )
              else
                FilledButton(
                  onPressed: () => Navigator.pop(context, const Nullable<SessionWorktreeOptions>(null)),
                  child: Text(strings.save),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
