import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../connection/dial.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import 'choose.dart';
import 'model_picker.dart';
import 'runtime_info.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 在线时读取电脑设置，保存后以电脑的回复为准。
class ComputerOptions extends StatefulWidget {
  ComputerOptions(this.computer, {super.key, this.tidyOnly = false})
    : transport = computer.status == ConnectionStatus.open ? computer.client.transport : null;

  final Computer computer;

  /// Domo 设置里只展示这台电脑共用的自动整理。
  final bool tidyOnly;

  /// 没连上时为空，不显示。每次换连接都重读，打开着的选项弹层仍能保存。
  final Transport? transport;

  @override
  State<ComputerOptions> createState() => _ComputerOptionsState();
}

class _ComputerOptionsState extends State<ComputerOptions> {
  Computer get _computer => widget.computer;
  DaemonClient get _client => _computer.client;

  bool? _delegation;
  AgentApproval? _approval;
  bool _denied = false;
  bool? _cards;
  bool? _proxy;
  AssistSettings? _assist;
  int? _percent;
  final _saving = <Type>{};

  @override
  void initState() {
    super.initState();
    _readAll();
  }

  @override
  void didUpdateWidget(ComputerOptions old) {
    super.didUpdateWidget(old);
    if (widget.transport == old.transport) return;
    _delegation = _cards = _proxy = null;
    _approval = null;
    _assist = null;
    _percent = null;
    _denied = false;
    _readAll();
  }

  void _readAll() {
    if (widget.transport == null) return;
    final supports = _client.supports;
    if (supports((f) => f.contextRefresh)) _read(const GetContextSettings());
    if (widget.tidyOnly) return;
    // 全局委派是基础命令，没有单独的能力位。
    _read(const GetGlobalDelegationTools());
    if (supports((f) => f.agentApproval)) _read(const GetAgentApproval());
    if (supports((f) => f.assistSettings)) _read(const GetAssistSettings());
    if (supports((f) => f.instructionSettings) &&
        supports((f) => f.questionCards) &&
        supports((f) => f.questionBatches)) {
      _read(const GetInstructionSettings());
    }
    if (supports((f) => f.proxySettings)) _read(const GetProxySettings());
  }

  void _apply(CommandResult result) {
    if (!mounted) return;
    setState(() {
      switch (result) {
        case GlobalDelegationTools(:final enabled):
          _delegation = enabled;
        case AgentApproval():
          _approval = result;
        case InstructionSettings(:final questionCards):
          _cards = questionCards;
        case ProxySettings(:final system):
          _proxy = system;
        case AssistSettings():
          _assist = result;
        case ContextSettings(:final autoRefreshPercent):
          _percent = autoRefreshPercent;
        default:
          break;
      }
    });
  }

  Future<void> _read(Command command) async {
    try {
      _apply(await _client.request<CommandResult>(command));
    } on Exception catch (error) {
      if (!mounted || error is Disconnected) return;
      if (error is RequestFailed) {
        if (error.isCode('PeerUnsupported') || error.error is UnsupportedCapability) return;
        if (command is GetAgentApproval && error.isCode('PermissionDenied')) {
          setState(() => _denied = true);
          return;
        }
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(Strings.of(context).settingsReadFailed('$error'))));
    }
  }

  Future<void> _save(Command command) async {
    if (!mounted) return;
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (_computer.status != ConnectionStatus.open) {
      messenger.showSnackBar(SnackBar(content: Text(strings.computerEditOffline)));
      return;
    }
    if (!_saving.add(command.runtimeType)) return;
    setState(() {});
    try {
      // 协议要求两项一起写。临提交再读另一项，不用进页面时的旧值覆盖它。
      if (command case SetAgentApproval(:final sessions, :final superAgent)) {
        final changeSessions = sessions != _approval!.sessions;
        final latest = await _client.request<AgentApproval>(const GetAgentApproval());
        // 已经离开页面也要写完，否则关掉的审批其实还开着。
        _apply(latest);
        command = SetAgentApproval(
          sessions: changeSessions ? sessions : latest.sessions,
          superAgent: changeSessions ? latest.superAgent : superAgent,
        );
      }
      _apply(await _client.request<CommandResult>(command));
    } on Exception catch (error) {
      if (mounted && command is SetAgentApproval && error is RequestFailed && error.isCode('PermissionDenied')) {
        setState(() => _denied = true);
      }
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(error is Disconnected ? strings.changeInterrupted : strings.changeFailed('$error'))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving.remove(command.runtimeType));
    }
  }

  Widget _toggle(String label, String description, bool value, Command command) {
    final enabled = !_saving.contains(command.runtimeType) && !(command is SetAgentApproval && _denied);
    return MergeSemantics(
      child: SettingRow(
        label,
        description: description,
        trailing: Switch(value: value, onChanged: enabled ? (_) => _save(command) : null),
        onTap: enabled ? () => _save(command) : null,
      ),
    );
  }

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
    child: Text(text, style: context.sizes.meta(context.colors.textSecondary)),
  );

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    if (widget.tidyOnly) {
      final percent = _percent;
      return SettingRow(
        s.domoTidy,
        description: s.domoTidyDesc,
        value: percent == null ? null : _threshold(s, percent),
        onTap: percent == null || _saving.contains(SetContextSettings) ? null : () => _choosePercent(s, percent),
      );
    }
    if (widget.transport == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_assist case final assist?)
          Section(
            title: s.assistGroup,
            divided: true,
            children: [
              _note(s.assistDesc),
              _assistRow(s, assist.title, naming: true),
              if (assist.suggestion case final suggestion? when _client.supports((f) => f.inputSuggestions))
                _assistRow(s, suggestion, naming: false),
            ],
          ),
        if (_cards case final cards?)
          Section(
            title: s.instructionsGroup,
            children: [
              _toggle(s.questionCards, s.questionCardsDesc, cards, SetInstructionSettings(questionCards: !cards)),
            ],
          ),
        if (_proxy case final proxy?)
          Section(
            title: s.proxyGroup,
            children: [_toggle(s.systemProxy, s.systemProxyDesc, proxy, SetProxySettings(system: !proxy))],
          ),
        if (_delegation != null || _approval != null || _denied)
          Section(
            title: s.collaboration,
            divided: true,
            children: [
              if (_delegation case final enabled?)
                _toggle(s.delegationTools, s.delegationToolsDesc, enabled, SetGlobalDelegationTools(enabled: !enabled)),
              if (_approval case AgentApproval(:final sessions, :final superAgent)) ...[
                _toggle(
                  s.approvalChats,
                  s.approvalChatsDesc,
                  sessions,
                  SetAgentApproval(sessions: !sessions, superAgent: superAgent),
                ),
                _toggle(
                  s.approvalDomo,
                  s.approvalDomoDesc,
                  superAgent,
                  SetAgentApproval(sessions: sessions, superAgent: !superAgent),
                ),
              ],
              if (_denied) _note(s.approvalDenied),
            ],
          ),
        if (_percent case final percent?)
          Section(
            title: s.tidyTitle,
            children: [
              SettingRow(
                s.tidyPercent,
                description: s.tidyDesc,
                value: _threshold(s, percent),
                onTap: _saving.contains(SetContextSettings) ? null : () => _choosePercent(s, percent),
              ),
            ],
          ),
      ],
    );
  }

  String _threshold(Strings s, int percent) => percent == 100 ? s.optionOff : '$percent%';

  void _choosePercent(Strings s, int percent) {
    // CLI 还可以设成非 5 的倍数。
    final choices = {for (var n = 50; n <= 100; n += 5) n, percent}.toList()..sort();
    choose(
      context,
      s.tidyPercent,
      () => [
        for (final n in choices)
          (
            title: _threshold(s, n),
            detail: null,
            selected: n == percent,
            danger: false,
            onTap: () {
              if (n != percent) _save(SetContextSettings(autoRefreshPercent: n));
            },
          ),
      ],
      listenable: _computer,
    );
  }

  Widget _assistRow(Strings s, AssistModel current, {required bool naming}) {
    final title = naming ? s.namingTitle : s.suggestionTitle;
    final runtime = _computer.runtimeById(current.runtimeId ?? '');
    final summary = switch (current.mode) {
      AssistModelMode.auto => s.assistAuto,
      AssistModelMode.off => s.optionOff,
      AssistModelMode.model => runtime == null ? current.model : modelOf(runtime, current.model),
    };
    void save(AssistModel next) {
      if (current.mode == next.mode && current.runtimeId == next.runtimeId && current.model == next.model) return;
      _save(naming ? SetAssistSettings(title: next) : SetAssistSettings(suggestion: next));
    }

    return SettingRow(
      title,
      description: naming ? s.namingDesc : s.suggestionDesc,
      value: summary,
      onTap: _saving.contains(SetAssistSettings)
          ? null
          : () => choose(
              context,
              title,
              () => [
                (
                  title: s.assistAuto,
                  detail: naming ? s.namingAutoDesc : s.suggestionAutoDesc,
                  selected: current.mode == AssistModelMode.auto,
                  danger: false,
                  onTap: () => save(const AssistModel(mode: AssistModelMode.auto)),
                ),
                (
                  title: s.assistModel,
                  detail: naming ? s.namingModelDesc : s.suggestionModelDesc,
                  selected: current.mode == AssistModelMode.model,
                  danger: false,
                  onTap: _computer.runtimes.any((r) => _blocked(s, r) == null)
                      ? () => _chooseAgent(s, current, save)
                      : null,
                ),
                (
                  title: s.optionOff,
                  detail: naming ? s.namingOffDesc : s.suggestionOffDesc,
                  selected: current.mode == AssistModelMode.off,
                  danger: false,
                  onTap: () => save(const AssistModel(mode: AssistModelMode.off)),
                ),
              ],
              listenable: _computer,
            ),
    );
  }

  String? _blocked(Strings s, Runtime runtime) {
    if (const {'agy', 'grok', 'cursor'}.contains(runtime.harness)) return s.assistOwnOnly;
    if (runtime.models.isNotEmpty) return null;
    final status = discoveryOf(runtime);
    return status == RuntimeDiscoveryStatus.ready ? s.assistNoModels : discoveryLabel(s, status);
  }

  void _chooseAgent(Strings s, AssistModel current, ValueChanged<AssistModel> save) {
    if (!mounted) return;
    choose(
      context,
      s.assistant,
      () => [
        for (final runtime in _computer.runtimes)
          (
            title: runtimeDisplayName(runtime, _computer.runtimes),
            detail: _blocked(s, runtime),
            selected: current.runtimeId == runtime.id,
            danger: false,
            onTap: _blocked(s, runtime) == null ? () => _chooseModel(runtime.id, current, save) : null,
          ),
      ],
      listenable: _computer,
    );
  }

  void _chooseModel(String id, AssistModel current, ValueChanged<AssistModel> save) {
    if (!mounted) return;
    chooseModel(
      context,
      current: () {
        final runtime = _computer.runtimeById(id);
        if (runtime == null) return null;
        return (runtime, SessionConfig(modelId: current.runtimeId == id ? current.model : null));
      },
      listenable: _computer,
      onChanged: (config) => save(AssistModel(mode: AssistModelMode.model, runtimeId: id, model: config.modelId)),
    );
  }
}
