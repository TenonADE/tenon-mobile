import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'batch_draft.dart';
import 'message_input.dart';
import 'reply.dart';
import 'session_images.dart';
import 'timeline.dart';
import 'uploads.dart';

/// 发送或停止没有成功。
class ActionFailure {
  const ActionFailure({this.error, this.unconfirmed = false, this.stopping = false, this.mentions = false});

  final ProtocolError? error;

  /// 电脑也不确定 Agent 有没有收到。
  final bool unconfirmed;

  /// 失败的是停止，不是发送。
  final bool stopping;

  /// 没发出的消息里 @ 了搭档。
  final bool mentions;
}

/// 取更早一页的状态。
enum OlderPage { idle, loading, failed }

/// 一个会话的消息流、输入内容和发送状态。
class Conversation extends ChangeNotifier {
  Conversation(this._client, this.sessionId, {MessageInput? draft, this.onConfigured})
    : draft = draft ?? MessageInput();

  final DaemonClient _client;
  bool get ordinary => _client.ordinary;
  final String sessionId;

  /// 改过的模型和权限随消息发出、电脑收下后调用。
  final void Function(SessionConfig config)? onConfigured;
  late final images = SessionImages(_client, sessionId);

  /// 输入框里的内容。电脑确认收到后才清空。
  final MessageInput draft;

  /// 随消息发出的照片和文件。
  late final uploads = Uploads(_client)..addListener(notifyListeners);

  /// 改过的模型和权限，随下一轮发出。读到电脑上已经生效的会话，或没发送就离开后清掉。
  SessionConfig? _nextConfig;

  /// [_nextConfig] 是给哪个 Agent 选的。
  String? _nextRuntimeId;

  /// 电脑已经收下 [_nextConfig]。
  bool _configured = false;

  /// 下一条消息用的配置。
  SessionConfig configOf(Session session) => _nextConfig ?? session.config;

  void configure(Session session, SessionConfig config) {
    _nextConfig = config;
    _nextRuntimeId = session.runtimeId;
    _configured = false;
    notifyListeners();
  }

  /// 去了别的对话或页面，没发出的选择恢复原样。已经提交的消息自己带着配置。
  void leave() {
    if (_nextConfig == null) return;
    _nextConfig = null;
    notifyListeners();
  }

  /// 读到了新的 [session]。改动已经生效，或在别处换了 Agent 时不再留着。
  void settle(Session session) {
    if (_nextConfig == null || !_configured && session.runtimeId == _nextRuntimeId) return;
    _nextConfig = null;
    notifyListeners();
  }

  /// 提问卡填到一半的回答，和输入框里的话一起发出。卡片处理完才清空。
  final batch = ValueNotifier<BatchDraft?>(null);

  /// 最近发出、没被拒绝的回答。卡片更新前不能再改，也不重复发。
  BatchDraft? _sentBatch;

  /// 为 null 表示还没读到。
  Timeline? timeline;

  /// 内容是最新的。断线后到补齐之前为 false，这时的状态都是上次同步的。
  bool live = false;

  /// 没读到内容的原因，断线不算。连着时由 [reload] 重取，重连后自动重取。
  Exception? loadFailure;

  OlderPage older = OlderPage.idle;

  ActionFailure? failure;

  /// 已发出、还没确认结果的消息。
  ({String requestId, Command command})? _outgoing;

  // 列表滚出屏幕后仍记得请求。Ok 只表示受理，任务结束以委派条目为准。
  final _cancellations = <String, ({int revision, Exception? failure})>{};

  bool canCancel(DelegationItem item) =>
      _client.supports((features) => features.sessionCollaboration) &&
      !isWaiting(item) &&
      item.delegation.cancelPending != true &&
      !const {
        DelegationState.completed,
        DelegationState.failed,
        DelegationState.cancelled,
      }.contains(item.delegation.state);

  ({int revision, Exception? failure})? cancellation(Delegation task) {
    final request = _cancellations[task.id];
    return request?.revision == task.revision ? request : null;
  }

  Future<void> cancelDelegation(Delegation task) async {
    final item = timeline?.delegation(task.id);
    if (!live || item == null || item.delegation != task || !canCancel(item)) return;
    if (cancellation(task) case (failure: null, revision: _)) return;
    _cancellations[task.id] = (revision: task.revision, failure: null);
    notifyListeners();
    try {
      await _client.request<Ok>(CancelDelegation(sessionId: sessionId, delegationId: task.id));
    } on Exception catch (error) {
      if (cancellation(task) == null) return;
      _cancellations[task.id] = (revision: task.revision, failure: error);
      notifyListeners();
    }
  }

  /// 正在停止的一轮。
  String? _stoppingTurnId;

  void Function()? _unsubscribe;

  final _replies = <String, Reply>{};

  bool get sending => _outgoing != null;

  /// 发送途中断线，不知道电脑收到没有，连上后会核对。
  bool interrupted = false;

  /// 连上了，但基础中继核对不了带附件的消息。
  bool get uncheckable => interrupted && _client.transport != null && !uploads.supported;

  /// 不再等核对，内容留着给用户改。
  void stopWaiting() {
    if (!uncheckable) return;
    _outgoing = null;
    interrupted = false;
    failure = const ActionFailure(unconfirmed: true);
    _unlockBatch();
    notifyListeners();
  }

  bool get running => timeline?.activeTurnId != null;

  bool get stopping => running && _stoppingTurnId == timeline!.activeTurnId;

  /// 正在显示它的地方：会话页、“需要你”的弹层，以及替它显示待办的上级和 Domo 的会话页。
  int _viewers = 0;

  /// 这次打开时取的条数。
  int _limit = DaemonClient.pageSize;

  /// 会话页上次的内容，断线时先显示。
  Timeline? _lastPage;

  /// 正开着，或有消息还没确认结果。
  bool get inUse => _viewers > 0 || sending;

  /// 开始订阅，先取最近 [limit] 条。等用户处理的条目不论多早都会一起给出。
  ///
  /// 连着时重新取快照，不先显示过时的状态。[offline] 为 true 时先显示会话页上次的内容，连上后更新。
  void open({int limit = DaemonClient.pageSize, bool offline = false}) {
    // 别处只取了一条时，会话页打开要重取整屏。
    if (_viewers++ > 0 && limit <= _limit) return;
    _limit = limit;
    timeline = offline ? _lastPage : null;
    _subscribe();
  }

  /// 没读到时用户点重试。
  void reload() {
    _subscribe();
    notifyListeners();
  }

  void _subscribe() {
    _unsubscribe?.call();
    live = false;
    loadFailure = null;
    _unsubscribe = _client.subscribe(
      sessionId,
      limit: _limit,
      onLive: (value) {
        live = value;
        if (value) loadFailure = null;
        notifyListeners();
      },
      onFailed: (error) {
        loadFailure = error;
        notifyListeners();
      },
      onSnapshot: (snapshot) {
        timeline = Timeline(snapshot);
        older = OlderPage.idle;
        // 快照里还在等，说明之前的结果没有生效，可以重新处理。
        _replies.removeWhere((id, reply) => reply.done || !_isPending(id));
        if (batch.value case final draft? when !_isPending(draft.itemId)) batch.value = null;
        // 离开期间 Agent 没收到、卡片又在等时，把交上去的回答填回来。
        if (_sentBatch case final sent? when _isPending(sent.itemId)) {
          batch.value ??= sent;
          if (!sending) _sentBatch = null;
        }
        notifyListeners();
      },
      onEvent: (event) {
        final before = event is ItemUpdated ? timeline!.item(event.item.id) : null;
        final shifted = timeline!.apply(event);
        if (event case ItemAdded(:final item) || ItemUpdated(:final item) when !isWaiting(item)) {
          if (item is DelegationItem && !canCancel(item)) _cancellations.remove(item.delegation.id);
          _replies.remove(item.id);
          if (batch.value?.itemId == item.id) batch.value = null;
        }
        // Agent 没收到这条消息，卡片恢复成等待，把交上去的回答填回来。
        if ((before, event) case (
          QuestionBatchItem(:final results?),
          ItemUpdated(item: QuestionBatchItem(:final id, status: QuestionBatchItemStatus.pending)),
        )) {
          batch.value = BatchDraft.of(id, results);
        }
        if (shifted) notifyListeners();
      },
    );
  }

  /// [page] 为 true 时是会话页关掉，没发出的选择作废。上级会话可能还在显示它的待办。
  void close({bool page = false}) {
    if (page) _nextConfig = null;
    if (--_viewers > 0) return;
    _unsubscribe?.call();
    _unsubscribe = null;
    live = false;
    older = OlderPage.idle;
    if (timeline case final timeline?) {
      // “需要你”的弹层只取一条，不能盖掉会话页的整屏内容。
      _limit < DaemonClient.pageSize ? _lastPage?.refresh(timeline) : _lastPage = timeline;
    }
  }

  /// 取更早的一页，同一时间只取一页。失败后只有 [retry] 才再取，断线时等连上后接着取。
  Future<void> loadOlder({bool retry = false}) async {
    if (timeline?.before == null || older == OlderPage.loading || (older == OlderPage.failed && !retry)) return;
    older = OlderPage.loading;
    notifyListeners();
    await _fetchOlder();
  }

  Future<void> _fetchOlder() async {
    final timeline = this.timeline!;
    Snapshot? page;
    try {
      page = await _client.request<Snapshot>(
        GetSnapshot(sessionId: sessionId, limit: DaemonClient.pageSize, before: timeline.before),
      );
    } on Disconnected {
      // 仍算加载中，由 [confirm] 重取。
      return;
    } on Exception catch (error) {
      debugPrint('取更早的内容失败 $sessionId: $error');
    }
    // 期间重取过首屏或离开了页面，这一页作废。
    if (timeline != this.timeline) return;
    if (page != null) timeline.prepend(page);
    older = page == null ? OlderPage.failed : OlderPage.idle;
    notifyListeners();
  }

  bool _isPending(String itemId) => switch (timeline!.item(itemId)) {
    null => false,
    final item => isWaiting(item),
  };

  /// 对一条等待处理的请求的填写和提交状态。
  Reply replyTo(String itemId) => _replies[itemId] ??= Reply(_client);

  /// 处理一条请求，返回电脑是否接受。
  Future<bool> respond(String itemId, Command command) => replyTo(itemId).submit(command);

  /// 电脑能不能收提问卡的回答。
  bool get supportsBatch => _client.supports((features) => features.questionBatches);

  /// 回答已经发出，在等结果或等卡片更新。
  bool get batchLocked => sending || (_sentBatch != null && identical(batch.value, _sentBatch));

  /// 现在发送会带上的回答。一题没答时没有，按普通消息发送。
  BatchDraft? get _readyBatch => switch (batch.value) {
    final draft? when supportsBatch && !batchLocked && draft.answered > 0 => draft,
    _ => null,
  };

  bool get canSend =>
      !sending &&
      timeline != null &&
      uploads.ready &&
      (draft.text.trim().isNotEmpty || uploads.files.isNotEmpty || _readyBatch != null);

  /// 改提问卡 [item] 里第 [index] 题的填写。
  void pick(QuestionBatchItem item, int index, BatchPick Function(BatchPick pick) change) {
    if (batchLocked) return;
    final draft = _draftOf(item);
    batch.value = draft.put(index, change(draft.picks[index]));
  }

  BatchDraft _draftOf(QuestionBatchItem item) => switch (batch.value) {
    final draft? when draft.itemId == item.id => draft,
    _ => BatchDraft.empty(item),
  };

  /// 从提问卡上发送，输入框里的话一起发出。[recommended] 为 true 时没答的题都按推荐。
  Future<void> sendBatch(QuestionBatchItem item, {bool recommended = false}) async {
    if (batchLocked) return;
    if (recommended) batch.value = _draftOf(item).recommended();
    await send();
  }

  /// 空闲时开始新一轮，进行中则插话。
  Future<void> send() async {
    if (!canSend) return;
    final text = draft.text.trim();
    final batch = _readyBatch;
    if (batch != null) _sentBatch = batch;
    final answers = batch?.answers;
    final partners = _partners;
    final attachments = _attachments;
    await _deliver(switch (timeline!.activeTurnId) {
      null => SendTurn(
        sessionId: sessionId,
        text: text,
        answers: answers,
        partners: partners,
        attachments: attachments,
        config: _nextConfig,
      ),
      final turnId => SteerTurn(
        sessionId: sessionId,
        turnId: turnId,
        text: text,
        answers: answers,
        partners: partners,
        attachments: attachments,
      ),
    });
  }

  /// 会话刚建好，还没读到内容，直接作为第一轮发出。[files] 已经传完。
  Future<void> sendFirst(Draft first, List<UploadFile> files) {
    draft
      ..partners = first.partners
      ..text = first.text;
    uploads.files.addAll(files);
    return _deliver(SendTurn(sessionId: sessionId, text: first.text, partners: _partners, attachments: _attachments));
  }

  /// 协议里不能是空列表。
  List<PartnerRef>? get _partners => draft.partners.isEmpty ? null : draft.partners;

  List<String>? get _attachments => uploads.files.isEmpty ? null : [for (final file in uploads.files) file.id];

  /// 重新连上后，用同一个请求 ID 再发一次来核对结果，电脑不会执行两次。没取完的一页也重取。
  Future<void> confirm() async {
    for (final reply in _replies.values) {
      unawaited(reply.confirm());
    }
    if (older == OlderPage.loading) unawaited(_fetchOlder());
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
      if (!error.isCode('TurnNotActive')) failure = ActionFailure(error: error.error, stopping: true);
    }
    notifyListeners();
  }

  Future<void> _deliver(Command command, [String? id]) async {
    final requestId = id ?? newRequestId();
    final config = _nextConfig;
    _outgoing = (requestId: requestId, command: command);
    final attachments = switch (command) {
      SendTurn(:final attachments) || SteerTurn(:final attachments) => attachments,
      _ => null,
    };
    // 核对时可能只连上了基础中继，保留原命令和请求 ID，等能传附件再核对。
    interrupted = attachments != null && !uploads.supported;
    failure = null;
    notifyListeners();
    if (interrupted) return;
    try {
      await _client.request<CommandResult>(command, requestId: requestId);
      draft.clear();
      if (attachments != null) uploads.clear(attachments);
      if (command case SendTurn(:final config?)) {
        // 等结果时又改过的留到再下一条。
        _configured = identical(config, _nextConfig);
        onConfigured?.call(config);
      }
    } on Disconnected {
      interrupted = true;
      return notifyListeners();
    } on RequestFailed catch (error) {
      // 插话时这一轮刚好结束，电脑明确没有收下，改为开始新一轮。断线后核对时情况可能变了，交给用户决定。
      if (command case SteerTurn(:final text, :final answers, :final partners, :final attachments)
          when id == null && error.isCode('TurnNotActive')) {
        return _deliver(
          SendTurn(
            sessionId: sessionId,
            text: text,
            answers: answers,
            partners: partners,
            attachments: attachments,
            config: config,
          ),
        );
      }
      _unlockBatch();
      failure = ActionFailure(
        error: error.error,
        unconfirmed: command is SteerTurn && (error.isCode('SteerUnconfirmed') || error.isCode('InternalError')),
        mentions: switch (command) {
          SendTurn(:final partners) || SteerTurn(:final partners) => partners != null,
          _ => false,
        },
      );
    } on FormatException {
      // 电脑答复了，但这个版本读不懂。
      failure = const ActionFailure(unconfirmed: true);
      _unlockBatch();
    }
    _outgoing = null;
    notifyListeners();
  }

  /// 没发成，回答可以再改。卡片已经更新过时留着交上去的，恢复等待后填回来。
  void _unlockBatch() {
    if (batch.value != null) _sentBatch = null;
  }
}
