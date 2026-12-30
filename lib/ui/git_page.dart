import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import 'app_shell.dart';
import 'file_paths.dart';
import 'files_page.dart';
import 'line_icon.dart';
import 'session_page.dart';
import 'session_panel_page.dart';
import 'theme.dart';

bool hasGitPanel(Computer computer) {
  final plugin = computer.plugin('git');
  return plugin != null &&
      plugin.builtin == true &&
      plugin.enabled &&
      plugin.manifest.contributes.panels?.any((p) => p.id == 'git' && p.kind == PluginPanelKind.web) == true;
}

/// 只允许回到这台电脑已知的本次委派，不用网页传入的 ID 去查询其他对话。
Session? gitRelatedSession(String root, String target, List<Session> sessions) {
  final visible = {
    for (final session in sessions)
      if (session.archived != true) session.id: session,
  };
  final seen = <String>{};
  var id = target;
  while (seen.add(id)) {
    final from = visible[id]?.delegatedFrom;
    if (from == null || from.peerId != null || from.deviceId != null) return null;
    if (from.sessionId == root) return visible[target];
    id = from.sessionId;
  }
  return null;
}

void openGit(BuildContext context, Computer computer, Session session, [PluginDiffLink? target]) {
  AppShell.open(
    context,
    SessionPanelPage(
      computer: computer,
      session: session,
      pluginId: 'git',
      title: (_) => 'Git',
      target: target,
      accepts: (payload) => gitAllowed(payload, target),
      acceptsState: gitStateAllowed,
      onSession: (context, id) {
        final child = gitRelatedSession(session.id, id, computer.sessions ?? []);
        if (child != null) SessionPage.open(context, computer, child);
      },
      initialState: computer.gitDrafts(session.id),
      onState: (state) {
        if (state case {'repo': String repo, 'drafts': Map<String, Object?> drafts}) {
          computer.saveGitDrafts(session.id, repo, drafts.cast());
        }
      },
    ),
  );
}

/// 和桌面的改动汇总一样，登记的项目可能包含子仓库。私有目录要先有仓库或工作树。
bool canOpenDiff(Computer computer, Session session, String path) {
  final root = fileRoots(computer, session).firstOrNull;
  final project = computer.projects.where((p) => p.id == session.projectId).firstOrNull;
  final openers = computer.plugin('git')?.manifest.contributes.openers;
  return hasGitPanel(computer) &&
      openers?.any((o) => o.panel == 'git' && o.accepts.contains(PluginOpenerAcceptsItem.diff)) == true &&
      root != null &&
      projectFile(path, root) != null &&
      !(project?.kind == ProjectKind.scratch && project?.repository == null && session.workspace?.worktree != true);
}

Widget? gitButton(BuildContext context, String path) {
  final scope = SessionScope.maybeOf(context);
  if (scope == null) return null;
  final SessionScope(:computer, :session) = scope;
  return ListenableBuilder(
    listenable: computer,
    builder: (context, _) {
      if (!canOpenDiff(computer, session, path)) {
        return const SizedBox.shrink();
      }
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: () => openGit(context, computer, session, PluginDiffLink(path: path)),
          icon: LineIcon(LineIcons.gitBranch, size: context.sizes.icon),
          label: Text(Strings.of(context).openInGit),
        ),
      );
    },
  );
}

bool _path(Object? value) =>
    value is String &&
    !value.startsWith('~') &&
    !value.contains(RegExp(r'[:\\\x00]')) &&
    !value.split('/').any((part) => part.isEmpty || part == '.' || part == '..');

bool _repo(Object? value) => value == '.' || _path(value);

bool _ref(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    !value.startsWith('-') &&
    !value.endsWith('.') &&
    !value.contains(RegExp(r'[\x00-\x20\x7f~^:?*\[\\]|\.\.|@\{')) &&
    !value.split('/').any((part) => part.isEmpty || part.startsWith('.') || part.endsWith('.lock'));

bool _hash(Object? value) => value is String && RegExp(r'^(?:[a-f0-9]{40}|[a-f0-9]{64})$').hasMatch(value);
bool _id(Object? value) => value is int && value > 0 && value <= 9007199254740991;
const _groups = {'conflicts', 'staged', 'unstaged', 'untracked'};

bool _historyFilters(Object? value) =>
    value is Map<String, Object?> &&
    value.entries.every((entry) {
      final data = entry.value;
      return switch (entry.key) {
        'branch' => _ref(data) && (data as String).startsWith(RegExp(r'refs/(heads|remotes)/')),
        'author' || 'query' => data is String && !data.contains(RegExp(r'[\x00\r\n]')),
        'path' => _path(data),
        'since' || 'until' => data is int && data >= 0 && data <= 253402300799,
        _ => false,
      };
    });

bool _push(Object? plan, Object? confirmed) =>
    plan is Map &&
    plan.length == 6 &&
    _ref(plan['source']) &&
    _hash(plan['head']) &&
    _ref(plan['remote']) &&
    _ref(plan['branch']) &&
    plan['setUpstream'] is bool &&
    confirmed is bool &&
    plan['isDefault'] == confirmed;

/// 逐项核对 plugins/git/src/messages.ts。仓库标识、路径和操作版本由插件执行前再次核对。
bool gitAllowed(Map<String, Object?> payload, PluginDiffLink? target) {
  final params = payload['params'];
  if (payload.length != 3 || !_id(payload['id']) || params is! Map<String, Object?>) return false;
  final method = payload['method'];
  final n = params.length;
  final repo = params['repo'];
  switch (method) {
    case 'start':
      return n == 0 || n == 1 && _repo(repo);
    case 'refresh':
    case 'scan':
      return n == 0;
    case 'visible':
      return n == 1 && params['visible'] is bool;
    case 'locate':
      return n == 1 && target != null && params['path'] == target.path;
  }
  if (!_repo(repo)) return false;
  final group = params['group'];
  final paths = params['paths'];
  final message = params['message'];
  final stamp = params['stamp'];
  final skip = params['skip'];
  final tree = params['tree'];
  return switch (method) {
    'select' || 'fetch' || 'branches' || 'worktrees' => n == 1,
    'worktreeChanges' => n == 2 && tree is String && tree.length == 64 && _hash(tree),
    'worktreeDiff' =>
      n == 4 && tree is String && tree.length == 64 && _hash(tree) && _groups.contains(group) && _path(params['path']),
    'log' => n == 2 && skip is int && skip >= 0 && skip <= 9007199254740991,
    'graph' =>
      _historyFilters(params['filters']) &&
          (n == 2 ||
              n == 3 &&
                  params['cursor'] is String &&
                  RegExp(r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$').hasMatch(params['cursor'] as String)),
    'commitDetail' => n == 2 && _hash(params['hash']),
    'diff' =>
      _path(params['path']) &&
          (n == 3 && _groups.contains(group) || _hash(params['commit']) && (n == 3 || n == 4 && _path(params['from']))),
    'stage' || 'unstage' => n == 2 && paths is List && paths.isNotEmpty && paths.length <= 1000 && paths.every(_path),
    'discard' =>
      n == 4 &&
          _path(params['path']) &&
          (group == 'unstaged' || group == 'untracked') &&
          stamp is String &&
          stamp.isNotEmpty &&
          !stamp.contains('\x00'),
    'commit' =>
      n == 3 &&
          message is String &&
          message.trim().isNotEmpty &&
          !message.contains('\x00') &&
          _hash(params['version']) &&
          (params['version'] as String).length == 64,
    'push' => n == 3 && _push(params['plan'], params['confirmed']),
    'pull' || 'create' => n == 2 && _ref(params['branch']),
    'switch' => _ref(params['branch']) && (n == 2 || n == 3 && _ref(params['remote'])),
    'cancel' || 'dismiss' => n == 2 && _id(params['op']),
    _ => false,
  };
}

bool _drafts(Object? value) =>
    value is Map<String, Object?> &&
    value.entries.every((e) => _repo(e.key) && e.value is String && !(e.value as String).contains('\x00'));

bool gitStateAllowed(Object? state) {
  if (state is! Map<String, Object?> ||
      state.length != 4 ||
      !_repo(state['repo']) ||
      !const {'changes', 'history', 'worktrees'}.contains(state['tab']) ||
      !_drafts(state['drafts']) ||
      utf8.encode(jsonEncode(state)).length > 15000) {
    return false;
  }
  final open = state['open'];
  if (open is! List || open.length > 1) return false;
  return open.every((key) {
    if (key is! String) return false;
    final at = key.indexOf(':');
    return at > 0 && _groups.contains(key.substring(0, at)) && _path(key.substring(at + 1));
  });
}
