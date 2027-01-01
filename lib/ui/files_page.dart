import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/artifact_files.dart';
import '../state/computer.dart';
import 'action_sheet.dart';
import 'app_shell.dart';
import 'file_paths.dart';
import 'git_page.dart';
import 'html_run_page.dart';
import 'line_icon.dart';
import 'new_task_page.dart';
import 'overview_sheet.dart';
import 'session_page.dart';
import 'session_panel_page.dart';
import 'terminal_page.dart';
import 'theme.dart';

/// 和电脑的 pluginContext 一样，子会话使用上级任务的目录。
List<String> fileRoots(Computer computer, Session session) {
  Session? lookup(String id) => computer.sessions?.where((s) => s.id == id).firstOrNull;
  var owner = lookup(session.id) ?? session;
  while (owner.parentSessionId != null) {
    final parent = lookup(owner.parentSessionId!);
    if (parent == null) break;
    owner = parent;
  }
  final project = computer.projects.where((p) => p.id == owner.projectId).firstOrNull;
  final root = owner.workspace?.path ?? project?.path;
  if (root == null || root.isEmpty) return const [];
  final repo = project?.repository;
  return [
    root,
    if (repo != null && repo.root == project!.path)
      for (final other in computer.projects)
        if (other.repository?.id == repo.id && other.path == other.repository?.root && other.path != root) other.path,
  ];
}

void _open(BuildContext context, Computer computer, Session session, [PluginFileLink? target]) {
  AppShell.open(
    context,
    SessionPanelPage(
      computer: computer,
      session: session,
      pluginId: 'files',
      title: (s) => s.filesTitle,
      target: target,
      accepts: (payload) => fileAllowed(payload, target),
      acceptsState: (state) => fileStateAllowed(state, target),
    ),
  );
}

class SessionPanelMenu extends StatelessWidget {
  const SessionPanelMenu(this.computer, this.session, {super.key, this.settings});

  final Computer computer;
  final Session session;

  /// 打开 Domo 设置，普通对话为 null。
  final VoidCallback? settings;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return IconButton(
      icon: LineIcon(LineIcons.dotsThree, size: context.sizes.iconToolbar, color: context.colors.textPrimary),
      tooltip: strings.sessionMore,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(44),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () => showActionSheet(context, strings.sessionMore, [
        SheetItem(strings.overview, icon: LineIcons.listBullets, onTap: () => showOverview(context, computer, session)),
        if (fileRoots(computer, session).isNotEmpty) ...[
          SheetItem(strings.filesTitle, icon: LineIcons.folder, onTap: () => _open(context, computer, session)),
          if (hasGitPanel(computer))
            SheetItem('Git', icon: LineIcons.gitBranch, onTap: () => openGit(context, computer, session)),
          SheetItem(
            strings.terminalTitle,
            icon: LineIcons.terminalWindow,
            onTap: () => openTerminal(context, computer, session),
          ),
        ],
        if (computer.canOpenTopic(session))
          SheetItem(
            strings.topicOpen,
            icon: LineIcons.chatPlus,
            onTap: () => AppShell.open(
              context,
              NewTaskPage(AppShell.of(context).widget.computers, computer: computer, main: session),
            ),
          ),
        if (settings case final settings?) SheetItem(strings.domoTitle, icon: LineIcons.gearSix, onTap: settings),
      ]),
    );
  }
}

/// 正文可能同时包含中文和 %20。Uri.decodeComponent 要求含转义的输入为 ASCII。
PluginFileLink? linkedReplyFile(String href, String root) {
  final encoded = href.replaceAllMapped(RegExp(r'[^\x00-\x7f]+'), (m) => Uri.encodeComponent(m[0]!));
  try {
    return linkedFile(encoded, root);
  } on ArgumentError {
    return null;
  }
}

PluginArtifactFileLink? htmlRunTarget(PluginFileLink target, ArtifactProblem? problem) {
  if (problem != null || target.line != null || !isHtmlFile(target.path)) return null;
  final path = artifactPath(target.path);
  return path == null ? null : PluginArtifactFileLink(path: path);
}

bool openFileLink(BuildContext context, String href) {
  final scope = SessionScope.maybeOf(context);
  if (scope == null) return false;
  final root = fileRoots(scope.computer, scope.session).firstOrNull;
  final target = root == null ? null : linkedReplyFile(href, root);
  if (target == null) return false;
  final computer = scope.computer;
  if (isHtmlFile(target.path)) {
    final problem = artifactProblem(computer.status, computer.client);
    final run = htmlRunTarget(target, problem);
    if (run != null) {
      openHtmlRun(context, computer, scope.session, run).then((source) {
        if (source == true && context.mounted) _open(context, computer, scope.session, target);
      });
      return true;
    }
    final strings = Strings.of(context);
    final reason = target.line != null
        ? strings.artifactLine
        : artifactMessage(strings, problem ?? ArtifactProblem.failed);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
    if (target.line == null && !computer.client.supports((features) => features.pluginPanels)) {
      return true;
    }
  }
  _open(context, computer, scope.session, target);
  return true;
}

/// 点击区域独立于所在行的展开按钮。保留工作树绝对路径，让插件重新核对 Git 登记。
/// [compact] 用在过程行里，高度和那一行相同，不把它撑高。
Widget? fileButton(BuildContext context, String path, {int? line, bool compact = false}) {
  final scope = SessionScope.maybeOf(context);
  if (scope == null) return null;
  final roots = fileRoots(scope.computer, scope.session);
  if (!workspaceFile(path, roots)) return null;
  final target = PluginFileLink(path: path, line: line != null && line > 0 ? line : null);
  return IconButton(
    tooltip: Strings.of(context).openInFiles,
    onPressed: () => _open(context, scope.computer, scope.session, target),
    style: IconButton.styleFrom(
      fixedSize: Size(44, compact ? context.sizes.stepRow : 44),
      minimumSize: Size.zero,
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: LineIcon(
      LineIcons.arrowSquareOut,
      size: compact ? 16 : context.sizes.icon,
      color: context.colors.textTertiary,
    ),
  );
}
