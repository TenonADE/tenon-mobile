part of 'conversation.dart';

/// 发送前的选择。提交后由待发队列保存原命令和请求 ID。
class AgentHandoff {
  Runtime? runtime;
  RemoteTarget? remote;
  SessionConfig? before;
  ValueChanged<Session>? open;

  void clear() {
    runtime = null;
    remote = null;
    before = null;
    open = null;
  }
}

extension AgentSwitch on Conversation {
  bool get inPlace => session?.topicOf != null || session != null && computer!.coordinates(session!);
  bool get canSwitch => session?.readOnly == false && (inPlace || timeline?.hasUserMessage == true);
  bool get switching => _outgoing?.sent is Handoff;
  bool get switchBusy => running || sendMode != SendMode.send;
  bool get switchSupported => !inPlace || _client.supports((f) => f.topics);
  bool get targetAvailable {
    final peer = handoff.remote?.peerId;
    if (peer == null) return true;
    final host = computer!;
    return host.canRun(host.remoteAgent(peer, handoff.runtime!.id));
  }

  bool get switchReady =>
      handoff.runtime == null ||
      canSwitch && live && computer!.usable && !switchBusy && switchSupported && targetAvailable;

  void pickAgent(Runtime next, [RemoteTarget? remote]) {
    final current = session;
    if (current == null || sending) return;
    if (current.runtimeId == next.id && current.remote?.peerId == remote?.peerId) return keepAgent();
    if (handoff.runtime?.id == next.id && handoff.remote?.peerId == remote?.peerId) return;
    // 换第二次仍以原对话为准，不能把中间选过的 Agent 的权限带给下一个。
    final source = (handoff.runtime == null ? _nextConfig : handoff.before) ?? current.config;
    final saved = computer!.choices.configOf(next, remote: remote);
    final plain = !inPlace && current.delegatedFrom == null;
    final mode = source.permissionMode ?? runtime?.capabilities.defaultPermissionMode;
    final carry = next.capabilities.permissionModes.contains(mode) ? mode : null;
    switchAgent(
      current,
      next,
      remote,
      SessionConfig(
        modelId: saved.modelId,
        options: saved.options,
        permissionMode: plain ? saved.permissionMode ?? carry : carry,
        planMode: next.capabilities.planMode && (source.planMode == true || plain && saved.planMode == true)
            ? true
            : null,
      ),
    );
  }
}
