import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/domo.dart';
import 'choose.dart';
import 'line_icon.dart';
import 'project_face.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

// 其他电脑只用本机已配对的目录，头像异步到达时一起更新。
Widget managedProjectIcon(Computer computer, String id, [ManagedRemoteProject? remote]) {
  final owner = remote == null ? computer : computer.peer(remote.peerId);
  if (owner == null) return const ProjectIcon(null, image: null, open: false);
  return ListenableBuilder(
    listenable: owner,
    builder: (context, _) {
      final project = owner.projects.where((p) => p.id == id).firstOrNull;
      return ProjectIcon(project, image: owner.imageOf(project), open: false);
    },
  );
}

class DomoProjects extends StatelessWidget {
  const DomoProjects(this.computer, this.bound, {super.key, this.sessionId, this.onChange, this.note});
  final Computer computer;
  final String? sessionId;
  final SessionPlugin bound;
  final ValueChanged<ProjectChange>? onChange;
  final String? note;

  void _toggle(String id, ManagedRemoteProject? remote, bool add) {
    onChange!((latest) {
      final local = {...?latest.projectIds};
      final others = [...?latest.remoteProjects];
      if (remote == null) {
        if (add) {
          local.add(id);
        } else {
          local.remove(id);
        }
      } else {
        others.removeWhere((item) => item.peerId == remote.peerId && item.projectId == id);
        if (add) others.add(remote);
      }
      return SessionPlugin(
        pluginId: latest.pluginId,
        projectIds: local.isEmpty ? null : local.toList(),
        remoteProjects: others.isEmpty ? null : others,
      );
    });
  }

  void _pick(BuildContext context) {
    final s = Strings.of(context);
    final supported = computer.client.supports((f) => f.remoteProjects);
    final result = supported ? computer.client.request<RemoteProjects>(ListRemoteProjects(sessionId: sessionId)) : null;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        Widget row(String id, String name, {ManagedRemoteProject? remote, String? reason}) {
          final selected = remote == null
              ? bound.projectIds?.contains(id) == true
              : bound.remoteProjects?.any((item) => item.peerId == remote.peerId && item.projectId == id) == true;
          return OptionRow((
            title: name,
            detail: reason,
            selected: selected,
            danger: false,
            onTap: !selected && reason != null ? null : () => _toggle(id, remote, !selected),
          ), leading: managedProjectIcon(computer, id, remote));
        }

        Widget label(String text) => Padding(
          padding: const EdgeInsets.all(SpaceTokens.space16),
          child: Text(text, style: context.sizes.meta(context.colors.textSecondary)),
        );
        return SafeArea(
          child: FutureBuilder(
            future: result,
            builder: (context, snapshot) => ListView(
              shrinkWrap: true,
              children: [
                label(computer.host.name),
                if (computer.newTask.projects.isEmpty) label(s.domoNoProjects),
                for (final p in computer.newTask.projects) row(p.id, p.name),
                if (!supported)
                  label(s.domoRemoteProjectsOld)
                else if (snapshot.hasError)
                  label(s.injectedFailed('${snapshot.error}'))
                else if (!snapshot.hasData)
                  label(s.injectedLoading),
                for (final peer in snapshot.data?.computers ?? const <RemoteComputer>[]) ...[
                  label(
                    [
                      computer.nameOf(peer.peerId) ?? peer.name,
                      if (peer.state != RemoteComputerState.online)
                        peer.error ??
                            (peer.state == RemoteComputerState.disabled ? s.toolProjectRevoked : s.delegationOffline),
                    ].join(' · '),
                  ),
                  for (final p in peer.projects)
                    row(
                      p.id,
                      p.name,
                      remote: ManagedRemoteProject(
                        peerId: peer.peerId,
                        projectId: p.id,
                        name: p.name,
                        computer: peer.name,
                      ),
                      reason: switch (p.unavailable) {
                        .removed => s.toolProjectRemoved,
                        .revoked => s.toolProjectRevoked,
                        .unsupported => s.toolProjectUnsupported,
                        .offline => s.delegationOffline,
                        null => peer.state == RemoteComputerState.online ? null : s.delegationOffline,
                      },
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    Widget item(String id, String title, [ManagedRemoteProject? remote]) => SettingRow(
      title,
      leading: managedProjectIcon(computer, id, remote),
      description: remote == null ? null : computer.nameOf(remote.peerId) ?? remote.computer,
      trailing: IconButton(
        tooltip: s.domoProjectRemove(title),
        icon: LineIcon(LineIcons.x, size: context.sizes.icon),
        onPressed: onChange == null ? null : () => _toggle(id, remote, false),
      ),
    );
    return Section(
      title: s.domoManaged,
      children: [
        for (final id in bound.projectIds ?? const <String>[])
          item(id, computer.projects.where((p) => p.id == id).firstOrNull?.name ?? id),
        for (final p in bound.remoteProjects ?? const <ManagedRemoteProject>[])
          item(p.projectId, p.name ?? p.projectId, p),
        SettingRow(
          s.addProject,
          icon: LineIcons.plus,
          description: note,
          onTap: onChange == null ? null : () => _pick(context),
        ),
      ],
    );
  }
}
