import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'conversation.dart';

/// Domo 只在发下一条消息时换 Agent，失败时原来的输入和选择都留着。
class DomoHandoff {
  Runtime? runtime;
  RemoteTarget? remote;
  bool busy = false;

  /// 选新 Agent 之前改过的模型和权限，取消时还给原来的 Agent。
  SessionConfig? before;

  void clear() {
    runtime = null;
    remote = null;
    before = null;
  }

  Future<bool> apply(Conversation chat, void Function() changed) async {
    final current = chat.session;
    final computer = chat.computer!;
    if (current == null || chat.running || chat.sendMode != SendMode.send || !computer.coordinates(current)) {
      chat.failure = const ActionFailure(
        error: CommandError(code: 'SessionBusy', message: 'Domo is busy'),
      );
      changed();
      return false;
    }
    final command = Handoff(
      sessionId: current.id,
      toRuntimeId: runtime!.id,
      remote: remote,
      config: chat.configOf(current),
    );
    busy = true;
    changed();
    try {
      final result = await computer.client.request<Session>(command);
      if (!computer.all().contains(computer)) return false;
      clear();
      computer.putSession(result);
      chat.settle(result);
      return true;
    } on RequestFailed catch (error) {
      chat.failure = ActionFailure(error: error.error);
    } on Exception {
      chat.failure = const ActionFailure(unconfirmed: true);
    } finally {
      busy = false;
      changed();
    }
    return false;
  }
}
