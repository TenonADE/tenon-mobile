import 'package:flutter/widgets.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'timeline.dart';

/// 发送或停止没有成功。
class ActionFailure {
  const ActionFailure({this.error, this.unconfirmed = false, this.stopping = false});

  final ProtocolError? error;

  /// 电脑也不确定助手有没有收到。
  final bool unconfirmed;

  /// 失败的是停止，不是发送。
  final bool stopping;
}

/// 一个会话的消息流、输入内容和发送状态。
class Conversation extends ChangeNotifier {
  Conversation(this._client, this.sessionId);

  final DaemonClient _client;
  final String sessionId;

  /// 输入框里的内容。电脑确认收到后才清空。
  final draft = TextEditingController();

  /// 为 null 表示还没读到。
  Timeline? timeline;

  ActionFailure? failure;

  /// 已发出、还没确认结果的消息。
  ({String requestId, Command command})? _outgoing;

  /// 正在停止的一轮。
  String? _stoppingTurnId;

  void Function()? _unsubscribe;

  bool get sending => _outgoing != null;

  /// 发送途中断线，不知道电脑收到没有，连上后会核对。
  bool interrupted = false;

  bool get running => timeline?.activeTurnId != null;

  bool get stopping => running && _stoppingTurnId == timeline!.activeTurnId;

  void open() {
    _unsubscribe = _client.subscribe(
      sessionId,
      onSnapshot: (snapshot) {
        timeline = Timeline(snapshot);
        notifyListeners();
      },
      onEvent: (event) {
        final loaded = timeline != null;
        if ((timeline ??= Timeline.empty()).apply(event) || !loaded) notifyListeners();
      },
    );
  }

  void close() {
    _unsubscribe?.call();
    _unsubscribe = null;
    // 再次打开时重新取快照，不先显示过时的状态。
    timeline = null;
  }

  /// 空闲时开始新一轮，进行中则插话。
  Future<void> send() async {
    final text = draft.text.trim();
    if (text.isEmpty || sending || timeline == null) return;
    await _deliver(switch (timeline!.activeTurnId) {
      null => SendTurn(sessionId: sessionId, text: text),
      final turnId => SteerTurn(sessionId: sessionId, turnId: turnId, text: text),
    });
  }

  /// 重新连上后，用同一个请求 ID 再发一次来核对结果，电脑不会执行两次。
  Future<void> confirm() async {
    if (_outgoing case (:final requestId, :final command) when interrupted) await _deliver(command, requestId);
  }

  Future<void> stop() async {
    final turnId = timeline?.activeTurnId;
    if (turnId == null || stopping) return;
    _stoppingTurnId = turnId;
    failure = null;
    notifyListeners();
    try {
      await _client.request<Ok>(CancelTurn(sessionId: sessionId, turnId: turnId));
    } on Disconnected {
      // 没停下的话，重连后可以再按一次。
      _stoppingTurnId = null;
    } on RequestFailed catch (error) {
      _stoppingTurnId = null;
      if (!_isCode(error, 'TurnNotActive')) failure = ActionFailure(error: error.error, stopping: true);
    }
    notifyListeners();
  }

  Future<void> _deliver(Command command, [String? id]) async {
    final requestId = id ?? newRequestId();
    _outgoing = (requestId: requestId, command: command);
    interrupted = false;
    failure = null;
    notifyListeners();
    try {
      await _client.request<CommandResult>(command, requestId: requestId);
      draft.clear();
    } on Disconnected {
      interrupted = true;
      return notifyListeners();
    } on RequestFailed catch (error) {
      // 插话时这一轮刚好结束，电脑明确没有收下，改为开始新一轮。断线后核对时情况可能变了，交给用户决定。
      if (command case SteerTurn(:final text) when id == null && _isCode(error, 'TurnNotActive')) {
        return _deliver(SendTurn(sessionId: sessionId, text: text));
      }
      failure = ActionFailure(
        error: error.error,
        unconfirmed: command is SteerTurn && (_isCode(error, 'SteerUnconfirmed') || _isCode(error, 'InternalError')),
      );
    } on FormatException {
      // 电脑答复了，但这个版本读不懂。
      failure = const ActionFailure(unconfirmed: true);
    }
    _outgoing = null;
    notifyListeners();
  }

  static bool _isCode(RequestFailed failure, String code) =>
      failure.error is CommandError && (failure.error as CommandError).code == code;
}
