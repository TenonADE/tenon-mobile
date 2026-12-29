import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/new_task.dart';
import 'choose.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'question_card.dart';
import 'runtime_info.dart';
import 'theme.dart';
import 'tokens.gen.dart';

String? agentFailure(Strings s, ProtocolError error) => switch (error) {
  CommandError(code: 'RemoteReadOnly') => s.remoteReadOnlyOnly,
  CommandError(code: 'RemoteFullAccessRequired') => s.remoteNeedsFull,
  CommandError(code: 'RemoteRuntimeUnavailable') => s.remoteGone,
  CommandError(code: 'RemotePeerOutdated') ||
  CommandError(code: 'PeerUnsupported', message: 'remoteRun') => s.remoteOld,
  CommandError(code: 'RuntimeNotInstalled') => s.assistantNotInstalled,
  CommandError(code: 'RuntimeNotLoggedIn') => s.assistantNotLoggedIn,
  _ => null,
};

String? remoteProblem(Strings s, Computer computer) {
  if (!computer.usable) return s.attachmentOffline;
  if (computer.client.ordinary) return s.remoteOrdinary;
  if (!computer.supportsRemotes) return s.remoteOld;
  if (computer.remoteError case final error?) return s.assistantsFailed(error);
  return null;
}

void chooseAgent(
  BuildContext context,
  Computer computer, {
  required String? id,
  required RemoteTarget? remote,
  required void Function(Runtime, RemoteTarget?) onPick,
  NewTask? task,
  String? blocked,
}) {
  final s = Strings.of(context);
  final style = context.sizes.meta(context.colors.textTertiary);
  if (computer.usable) task?.load(recheck: true);
  // 话题只能换本机 Agent。
  final topic = task?.main != null;
  if (!topic) computer.loadRemotes();
  List<Option> options() {
    final problem = !computer.usable ? s.attachmentOffline : blocked;
    if (problem != null) return [_note(problem)];
    return [
      for (final r in sortRuntimes(task?.runtimes ?? computer.runtimes))
        runtimeOption(s, r, selected: id == r.id && remote == null, onTap: () => onPick(r, null)),
    ];
  }

  choose(
    context,
    s.assistant,
    options,
    listenable: Listenable.merge([computer, task]),
    footer: () {
      if (topic || blocked != null || !computer.usable) return const SizedBox.shrink();
      final problem = remoteProblem(s, computer);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (problem != null)
            OptionRow(_note(problem))
          else if (computer.remotes.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16),
              child: Text(s.remoteGroup, style: style),
            ),
            for (final r in computer.remotes)
              OptionRow(_remoteOption(s, computer, r, id == r.runtime.id && remote?.peerId == r.peerId, onPick)),
          ],
        ],
      );
    },
  );
}

Option _note(String text) => (title: text, detail: null, selected: false, danger: false, onTap: null);

Option _remoteOption(
  Strings s,
  Computer computer,
  RemoteRuntime r,
  bool selected,
  void Function(Runtime, RemoteTarget?) pick,
) {
  final runtime = r.runtime;
  final name = computer.remoteName(r.peerId) ?? r.name;
  final agents = computer.remotes.where((other) => other.peerId == r.peerId).map((other) => other.runtime);
  final detail = switch (r.access) {
    PeerAccess.readOnly => s.remoteReadOnlyOnly,
    PeerAccess.collaborate => s.remoteNeedsFull,
    PeerAccess.full when r.remoteExecutionEnabled != true =>
      '${s.remoteEffect(computer.host.name)} ${s.remoteEnableElsewhere(computer.host.name)}',
    _ => runtime.discoveryError ?? discoveryLabel(s, discoveryOf(runtime)),
  };
  return (
    title: '$name · ${runtimeDisplayName(runtime, agents)}',
    detail: detail,
    selected: selected,
    danger: false,
    onTap: computer.canRun(r) ? () => pick(runtime, RemoteTarget(peerId: r.peerId)) : null,
  );
}

const _guides = {
  'claude': ('https://code.claude.com/docs/{lang}/quickstart', 'claude'),
  'codex': ('https://developers.openai.com/codex/cli/', 'codex login'),
  'agy': ('https://antigravity.google/docs/cli/install', 'agy'),
  'grok': ('https://docs.x.ai/build/overview', 'grok'),
  'cursor': ('https://cursor.com/cli', 'cursor-agent login'),
  'pi': ('https://pi.dev/docs/latest/quickstart', 'pi'),
};

/// 手机只能引导用户在项目电脑上安装、登录。
class AgentSetup extends StatelessWidget {
  const AgentSetup(this.task, {super.key});
  final NewTask task;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final agents = task.runtimes!;
    Widget install(String link) => TextButton(
      onPressed: () => openUrl(
        Uri.parse(link.replaceFirst('{lang}', s.localeName == 'zh' ? 'zh-CN' : 'en')),
        s,
        ScaffoldMessenger.of(context),
      ),
      child: Text(s.setupInstall),
    );
    final style = context.sizes.meta(context.colors.textSecondary);
    return Padding(
      padding: const EdgeInsets.all(SpaceTokens.space12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: SpaceTokens.space4,
        children: [
          Text(s.setupHint, style: style),
          if (agents.isEmpty)
            for (final entry in _guides.entries)
              Row(
                children: [
                  Expanded(child: Text(capitalize(entry.key), style: style)),
                  install(entry.value.$1),
                ],
              ),
          for (final r in agents)
            Row(
              children: [
                Expanded(child: Text('${runtimeDisplayName(r, agents)} · ${_status(s, r)}', style: style)),
                if (_guides[r.harness] case final guide?)
                  if (discoveryOf(r) == RuntimeDiscoveryStatus.notInstalled)
                    install(guide.$1)
                  else if (discoveryOf(r) == RuntimeDiscoveryStatus.notLoggedIn)
                    for (final command in [guide.$2, if (r.harness == 'pi') '/login'])
                      IconButton(
                        tooltip: s.setupCopy(command),
                        onPressed: () => copyText(context, command),
                        icon: LineIcon(LineIcons.copy, size: context.sizes.icon),
                      ),
              ],
            ),
          TextButton(onPressed: () => task.load(recheck: true), child: Text(s.runtimeRedetect)),
        ],
      ),
    );
  }

  String _status(Strings s, Runtime runtime) {
    final guide = _guides[runtime.harness];
    if (discoveryOf(runtime) == RuntimeDiscoveryStatus.notLoggedIn && guide != null) {
      return runtime.harness == 'pi' ? s.setupLoginThen(guide.$2, '/login') : s.setupLogin(guide.$2);
    }
    return runtime.discoveryError ?? discoveryLabel(s, discoveryOf(runtime));
  }
}
