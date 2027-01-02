import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import 'batch_draft.dart';
import 'computer.dart';
import 'drafts.dart';
import 'message_input.dart';
import 'model_config.dart';
import 'outbox.dart';
import 'reply.dart';
import 'reply_ask.dart';
import 'session_images.dart';
import 'timeline.dart';
import 'uploads.dart';

part 'handoff.dart';

/// 发送或停止没有成功。
class ActionFailure {
  const ActionFailure({
    this.error,
    this.unconfirmed = false,
    this.stopping = false,
    this.mentions = false,
    this.queued = false,
    this.storage = false,
    this.resource,
  });

  final ProtocolError? error;

  /// 电脑也不确定 Agent 有没有收到。
  final bool unconfirmed;

  /// 失败的是停止，不是发送。
  final bool stopping;

  /// 没发出的消息里 @ 了搭档。
  final bool mentions;
  final bool queued;
  final bool storage;
  final ResourceIssue? resource;
}

/// 取更早一页的状态。
enum OlderPage { idle, loading, failed }

enum SendMode { send, steer, queue }

/// 回复里一张卡片的状态。[view] 表示只供查看，[writing] 表示这条回复还没写完。
enum AskPhase { open, writing, view, sending, queued, answered, skipped }

/// 现在不能从卡片上发送的原因。
enum AskBlock { offline, question, handoff }

/// 一个会话的消息流、输入内容和发送状态。
class Conversation extends ChangeNotifier {
  Conversation(this._client, this.sessionId, {MessageInput? draft, this.onConfigured, this.computer, Drafts? drafts})
    : draft = draft ?? MessageInput(),
      _drafts = drafts,
      box = drafts?.box(computer!.host.id, sessionId) ?? Outbox() {
    drafts?.bindUploads(uploads, box);
    batch.value = box.answers ?? _outgoing?.answers;
    _sentBatch = _outgoing?.answers;
    interrupted = _outgoing != null;
    batch.addListener(() {
      if (box.answers != null) {
        box.answers = batch.value;
        _drafts?.changed();
      }
    });
  }

  final Outbox box;
  final Drafts? _drafts;
  final Computer? computer;
  Session? _opened;
  Session? get session => computer?.find(sessionId, on: computer)?.session ?? _opened;
  Runtime? get runtime {
    final current = session;
    if (current == null) return null;
    return computer?.agent(current.runtimeId, current.remote);
  }

  bool get steers => runtime?.capabilities.steer ?? true;

  /// 已归档的不在列表里，用户正开着时仍能发，发出后电脑会自动恢复它。
  bool get _available => computer == null || computer!.live && _following && !(session?.readOnly ?? false);
  bool get _following => _listed || _viewers > 0;

  final DaemonClient _client;
  bool get ordinary => _client.ordinary;
  final String sessionId;

  /// 改过的模型和权限随消息发出、电脑收下后调用。
  final void Function(SessionConfig config)? onConfigured;
  late final images = SessionImages(_client, sessionId);

  /// 空闲时直接发送，等确认后清空。插话或排队时立即腾出输入框。
  final MessageInput draft;

  /// 随消息发出的照片和文件。
  late final uploads = Uploads(_client)..addListener(notifyListeners);

  final handoff = AgentHandoff();

  /// 改过的模型和权限，随下一轮发出。读到电脑上已经生效的会话，或没发送就离开后清掉。
  SessionConfig? _nextConfig;

  /// [_nextConfig] 是给哪个 Agent 选的。
  String? _nextRuntimeId;
  String? _nextPeerId;

  /// 电脑已经收下 [_nextConfig]。
  bool _configured = false;

  /// 下一条消息用的配置。
  SessionConfig configOf(Session session) => _nextConfig ?? session.config;

  void configure(Session session, SessionConfig config) {
    if (switching) return;
    _nextConfig = config;
    _nextRuntimeId = session.runtimeId;
    _nextPeerId = session.remote?.peerId;
    _configured = false;
    notifyListeners();
  }

  /// 下一条消息换 [runtime] 来接着做。
  void switchAgent(Session session, Runtime runtime, RemoteTarget? remote, SessionConfig config) {
    if (sending) return;
    if (handoff.runtime == null) handoff.before = _nextConfig;
    handoff
      ..runtime = runtime
      ..remote = remote;
    configure(session, config);
  }

  /// 不换 Agent 了，之前给原来的 Agent 改的模型和权限照旧。
  void keepAgent() {
    if (handoff.runtime == null || switching) return;
    _nextConfig = handoff.before;
    handoff.clear();
    notifyListeners();
  }

  /// 去了别的对话或页面，没发出的选择恢复原样。已经提交的消息自己带着配置。
  void leave() {
    handoff.open = null;
    if (switching) return;
    handoff.clear();
    if (_nextConfig == null) return;
    _nextConfig = null;
    notifyListeners();
  }

  /// 读到了新的 [session]。改动已经生效，或在别处换了 Agent 时不再留着。
  void settle(Session session) {
    if (switching ||
        _nextConfig == null ||
        !_configured && session.runtimeId == _nextRuntimeId && session.remote?.peerId == _nextPeerId) {
      return;
    }
    handoff.clear();
    _nextConfig = null;
    notifyListeners();
  }

  /// 提问卡填到一半的回答，和输入框里的话一起发出。卡片处理完才清空。
  final batch = ValueNotifier<BatchDraft?>(null);

  /// 最近发出、没被拒绝的回答。卡片更新前不能再改，也不重复发。
  BatchDraft? _sentBatch;

  /// 为 null 表示还没读到。
  Timeline? timeline;

  // 磁盘里的内容只交给对话正文。队列、已读、审批和草稿始终只看真实订阅。
  Timeline? _preview;
  Timeline? get displayTimeline => timeline ?? _preview;
  Timeline? get recentPage => _limit >= DaemonClient.pageSize ? timeline ?? _lastPage : _lastPage;

  /// 内容是最新的。断线后到补齐之前为 false，这时的状态都是上次同步的。
  bool live = false;

  /// 短暂掉线期间保留显示。发送和推进队列仍须看真实订阅。
  bool get showLive =>
      live || (computer?.buffering == true && computer!.showRunning) || (_resuming && computer?.usable == true);
  bool _resuming = false;

  // 首屏可以先显示，但队列必须等订阅补齐才能用最近一轮的结果。
  bool _caughtUp = false;

  /// 没读到内容的原因，断线不算。连着时由 [reload] 重取，重连后自动重取。
  Exception? loadFailure;

  OlderPage older = OlderPage.idle;
  String? _fillingSteps;

  ActionFailure? failure;

  /// 已发出、还没确认结果的消息。
  Queued? get _outgoing => box.items.where((item) => item.sent != null).firstOrNull;
  bool _delivering = false;
  String? _awaitTurn;
  Timer? _retry;
  bool _listed = true;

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

  /// 托盘里显示的队列。输入框和卡片自己显示正在发的，断线没确认的除外。
  List<Queued> get queue => [
    for (final item in box.items)
      if (!item.direct && (item.card == null || item.sent == null || interrupted)) item,
  ];

  final _askDrafts = <String, AskDraft>{};

  /// 卡片上没发送的选择和填写。卡片滚出屏幕会销毁，所以放在这里。
  AskDraft askDraft(String reply, int index, ReplyAsk ask) => _askDrafts['$reply/$index'] ??= AskDraft(ask.initial);

  /// 卡片上的回答已经收下、消息还没到，这时不能再答一次。
  final _askSent = <({String card, String text})>[];

  /// 回复 [id] 里第 [index] 张卡现在的样子。只有用户自己的对话能操作，派出的任务、子 Agent 和归档的只供查看。
  ({AskPhase phase, List<String>? values}) askState(String id, int index) {
    const view = (phase: AskPhase.view, values: null);
    final timeline = displayTimeline;
    final reply = timeline?.item(id);
    if (timeline == null || reply is! AgentMessageItem) return view;
    final asks = ReplyAsk.of(reply);
    final later = timeline.allItems.skipWhile((item) => item.id != id).skip(1);
    final (:values, :skipped) = ReplyAsk.state(reply, index, later, timeline.isIncoming);
    if (values != null) return (phase: AskPhase.answered, values: values);
    List<String>? given(String? card, String text) =>
        card == id && ReplyAsk.answered(asks, text) == index ? asks[index].read(text) : null;
    for (final item in box.items) {
      if (given(item.card, item.text) case final values?) {
        return (phase: item.sent == null ? AskPhase.queued : AskPhase.sending, values: values);
      }
    }
    if (skipped) return (phase: AskPhase.skipped, values: null);
    for (final sent in _askSent) {
      if (given(sent.card, sent.text) case final values?) return (phase: AskPhase.sending, values: values);
    }
    final current = session;
    if (current == null ||
        current.readOnly ||
        current.parentSessionId != null ||
        current.topicOf != null ||
        current.delegatedFrom != null ||
        current.archived == true) {
      return view;
    }
    return (phase: timeline.writing(reply) ? AskPhase.writing : AskPhase.open, values: null);
  }

  /// 发消息会跳过正在等的提问，所以要先回答它。
  AskBlock? get askBlock => !live || !_available || _client.paused
      ? AskBlock.offline
      : timeline?.questionToSkip != null
      ? AskBlock.question
      : handoff.runtime != null
      ? AskBlock.handoff
      : null;

  /// 把卡片上的回答作为一条普通消息发出，输入框里的内容不动。[card] 是卡片所在的回复。
  Future<void> sendAsk(String card, String text) async {
    if (askBlock != null || isLongText(text) || box.items.any((item) => item.card == card && item.text == text)) return;
    final how = mode(text, false);
    final current = session;
    final item = Queued(
      id: newRequestId(),
      text: text,
      files: const [],
      partners: const [],
      config: _nextConfig ?? (how == SendMode.send ? null : current?.config),
      runtimeId: current?.runtimeId ?? _nextRuntimeId,
      peerId: current?.remote?.peerId,
      card: card,
    );
    failure = null;
    if (how != SendMode.queue) return _post(item, how);
    box.items.add(item);
    notifyListeners();
    await _save();
    pump();
  }

  /// 正在停止的一轮。
  String? _stoppingTurnId;

  void Function()? _unsubscribe;

  final _replies = <String, Reply>{};

  bool get sending => _outgoing?.direct == true;

  /// 发送途中断线，不知道电脑收到没有，连上后会核对。
  bool interrupted = false;

  /// 连上了，但基础中继核对不了带附件的消息。
  bool get uncheckable =>
      interrupted && !switching && _client.transport != null && _outgoing!.files.isNotEmpty && !uploads.supported;

  /// 不再等核对，内容留着给用户改。
  void stopWaiting() {
    if (!uncheckable) return;
    final item = _outgoing!;
    box.items.remove(item);
    if (!item.direct) _restore(item);
    box.paused = box.items.isNotEmpty;
    interrupted = false;
    unawaited(_save());
    failure = const ActionFailure(unconfirmed: true);
    _unlockBatch();
    notifyListeners();
  }

  String? get suggestionTurnId {
    if (!_ready ||
        _awaitTurn != null ||
        box.items.isNotEmpty ||
        draft.text.isNotEmpty ||
        draft.card != null ||
        uploads.files.isNotEmpty ||
        handoff.runtime != null ||
        !_client.supports((f) => f.inputSuggestions)) {
      return null;
    }
    final current = session;
    if (current == null || current.readOnly || current.delegatedFrom != null) return null;
    return timeline?.suggestionTurnId;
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
  bool get inUse => _viewers > 0 || _delivering || _listed && box.items.isNotEmpty;

  /// 有队列的会话独立于页面保持订阅。归档、移除和首次同步前不推进。
  void followQueue({required bool listed}) {
    _listed = listed;
    if (!listed) _retry?.cancel();
    if (_viewers == 0 && (!listed || box.items.isEmpty)) _detach();
    if (!_following || box.items.isEmpty) return;
    if (_unsubscribe == null) {
      _limit = DaemonClient.pageSize;
      _subscribe();
    }
    pump();
  }

  /// 开始订阅，先取最近 [limit] 条。等用户处理的条目不论多早都会一起给出。
  ///
  /// 连着时重新取快照，不先显示过时的状态。[offline] 为 true 时先显示会话页上次的内容，连上后更新。
  void open({Session? opened, int limit = DaemonClient.pageSize, bool offline = false}) {
    if (opened != null) {
      _opened = opened;
      final cached = computer?.cache.opened(sessionId);
      if (cached != null && _lastPage == null) _preview = Timeline(cached);
    }
    _viewers++;
    // 队列或别的页面已经取够了就接着用。只取了一条的，会话页打开要重取整屏。
    if (_unsubscribe != null && limit <= _limit && loadFailure == null) {
      // 队列已经订阅了首屏，打开会话时才需要补齐过程。
      if (_viewers == 1 && limit >= DaemonClient.pageSize && timeline != null && older == OlderPage.idle) {
        _completeSteps();
      }
      return;
    }
    _detach();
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
    live = _caughtUp = _resuming = false;
    loadFailure = null;
    _unsubscribe = _client.subscribe(
      sessionId,
      limit: _limit,
      onLive: (value) {
        live = value;
        _resuming = false;
        if (value) {
          loadFailure = null;
        } else {
          _caughtUp = false;
        }
        notifyListeners();
      },
      onFailed: (error) {
        _resuming = false;
        loadFailure = error;
        notifyListeners();
      },
      onCaughtUp: () {
        _caughtUp = true;
        pump();
        if (box.items.isNotEmpty || suggestionTurnId != null) notifyListeners();
      },
      onSnapshot: (snapshot) {
        _preview = null;
        timeline = Timeline(snapshot);
        if (_limit >= DaemonClient.pageSize) computer?.cache.changed();
        _awaitTurn = null;
        _askSent.clear();
        _fillingSteps = null;
        _completeSteps();
        // 快照里还在等，说明之前的结果没有生效，可以重新处理。
        _replies.removeWhere((id, reply) => reply.done || !_isPending(id));
        if (batch.value case final draft? when !_isPending(draft.itemId)) batch.value = null;
        // 离开期间 Agent 没收到、卡片又在等时，把交上去的回答填回来。
        if (_sentBatch case final sent? when _isPending(sent.itemId)) {
          batch.value ??= sent;
          if (_outgoing == null) _sentBatch = null;
        }
        notifyListeners();
      },
      onEvent: (event) {
        final before = event is ItemUpdated ? timeline!.item(event.item.id) : null;
        final shifted = timeline!.apply(event);
        if (computer?.cache.pages.containsKey(sessionId) == true) computer!.cache.changed();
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
        if (event is TurnStarted || event is TurnEnded || event is ItemAdded || event is ItemUpdated) pump();
      },
    );
  }

  /// [page] 为 true 时是会话页关掉，没发出的选择作废。上级会话可能还在显示它的待办。
  void close({bool page = false}) {
    if (page) {
      handoff.open = null;
      _preview = null;
      _opened = null;
      if (!switching) {
        handoff.clear();
        _nextConfig = null;
      }
    }
    if (--_viewers > 0) return;
    if (!_listed || box.items.isEmpty) _detach();
  }

  void _detach() {
    if (_unsubscribe == null) return;
    _unsubscribe?.call();
    _unsubscribe = null;
    live = _caughtUp = _resuming = false;
    older = OlderPage.idle;
    _fillingSteps = null;
    if (timeline case final timeline?) {
      // “需要你”的弹层只取一条，不能盖掉会话页的整屏内容。
      _limit < DaemonClient.pageSize ? _lastPage?.refresh(timeline) : _lastPage = timeline;
    }
  }

  /// 只补最初遇到的那一段。补回的页即使从另一段步骤开始，也在这里停下。
  void _completeSteps() {
    final timeline = this.timeline!;
    final id = _viewers > 0 && _limit >= DaemonClient.pageSize && timeline.before != null
        ? timeline.leadingSteps
        : null;
    if (id != null && (_fillingSteps == null || id == _fillingSteps)) {
      _fillingSteps = id;
      older = OlderPage.loading;
      unawaited(_fetchOlder());
    } else {
      _fillingSteps = null;
      older = OlderPage.idle;
    }
  }

  /// 取更早的一页，同一时间只取一页。失败后只有 [retry] 才再取，断线时等连上后接着取。
  Future<void> loadOlder({bool retry = false, int limit = DaemonClient.pageSize}) async {
    if (timeline?.before == null || older == OlderPage.loading || (older == OlderPage.failed && !retry)) return;
    older = OlderPage.loading;
    notifyListeners();
    await _fetchOlder(limit);
  }

  Future<void> _fetchOlder([int limit = DaemonClient.pageSize]) async {
    final timeline = this.timeline!;
    Snapshot? page;
    try {
      page = await _client.request<Snapshot>(
        GetSnapshot(sessionId: sessionId, limit: _fillingSteps == null ? limit : 200, before: timeline.before),
      );
    } on Disconnected {
      // 仍算加载中，由 [confirm] 重取。
      return;
    } on Exception catch (error) {
      debugPrint('取更早的内容失败 $sessionId: $error');
    }
    // 期间重取过首屏或离开了页面，这一页作废。
    if (timeline != this.timeline || older != OlderPage.loading) return;
    if (page == null) {
      older = OlderPage.failed;
    } else {
      timeline.prepend(page);
      _completeSteps();
    }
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

  bool get supportsSkipping => _client.supports((features) => features.questionSkipping);

  Future<bool> skipQuestion(String id) => respond(id, SkipQuestion(sessionId: sessionId, questionId: id));

  /// 电脑能不能收提问卡的回答。
  bool get supportsBatch => _client.supports((features) => features.questionBatches);

  /// 回答已经发出，在等结果或等卡片更新。
  bool get batchLocked =>
      sending ||
      (_sentBatch != null && identical(batch.value, _sentBatch)) ||
      box.items.any((item) => item.answers != null && item.answers!.itemId == timeline?.openBatch?.id);

  /// 现在发送会带上的回答。一题没答时没有，按普通消息发送。
  BatchDraft? get _readyBatch => switch (batch.value) {
    final draft? when supportsBatch && !batchLocked && draft.answered > 0 => draft,
    _ => null,
  };

  bool get canSend =>
      !sending &&
      switchReady &&
      timeline != null &&
      !isLongText(draft.text) &&
      draft.supported(_client, computer?.host.deviceId) &&
      (!draft.hasResources || computer != null && computer!.resourceIssue(draft.mentions) == null) &&
      (computer?.canStartCard(draft.card) ?? true) &&
      uploads.ready &&
      uploads.files.length <= maxUploads &&
      (draft.canSubmit(uploads.files.isNotEmpty) || _readyBatch != null && (handoff.runtime == null || inPlace));

  /// 现在能不能把工作台里的 [ref] 引用到草稿里。只读的子会话没有输入框。
  bool canCite(SessionMention ref) {
    final host = computer;
    final current = session;
    if (host == null || current == null || current.readOnly || sending) return false;
    if (host.sessions?.any((s) => s.id == current.parentSessionId) ?? false) return false;
    return supportsMentions(_client, draft.partners, [
          ...draft.mentions,
          if (!draft.cites(ref, host.host.deviceId)) ref,
        ], host.host.deviceId) &&
        host.resourceIssue([ref]) == null;
  }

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
    if (batchLocked || handoff.runtime != null && !inPlace) return;
    if (recommended) batch.value = _draftOf(item).recommended();
    await send();
  }

  SendMode mode(String text, bool needsSteerReferences, {bool startsTodo = false}) {
    if (_outgoing != null || _awaitTurn != null) return SendMode.queue;
    if (!running) return SendMode.send;
    if (startsTodo ||
        !steers ||
        needsSteerReferences && !_client.supports((f) => f.steerReferences) ||
        RegExp(r'^/[^\s/]+(\s|$)').hasMatch(text.trim())) {
      return SendMode.queue;
    }
    return SendMode.steer;
  }

  SendMode get sendMode => mode(
    draft.text,
    draft.partners.isNotEmpty || draft.mentions.any((m) => m.kind == null),
    startsTodo: draft.card?.startsTodo == true,
  );

  Future<void> send({bool queue = false, ValueChanged<Session>? open}) async {
    if (!canSend) return;
    final next = handoff.runtime;
    final mode = sendMode;
    final current = session;
    final answers = next != null && !inPlace ? null : _readyBatch;
    final direct = mode == SendMode.send;
    final message = draft.trimmed;
    final item = Queued(
      id: newRequestId(),
      direct: direct,
      text: message.text,
      files: [...uploads.files],
      partners: message.partners,
      mentions: message.mentions,
      answers: answers,
      skips: answers == null ? timeline?.questionToSkip : null,
      config: _nextConfig ?? (direct ? null : current?.config),
      runtimeId: current?.runtimeId ?? _nextRuntimeId,
      peerId: current?.remote?.peerId,
    );
    failure = null;
    if (answers != null) _sentBatch = answers;
    if (next != null) {
      handoff.open = open;
      item.sent = Handoff(sessionId: sessionId, toRuntimeId: next.id, remote: handoff.remote, config: _nextConfig);
      box.items.insert(0, item);
      return _deliver(item, posting: true);
    }
    if (!direct) {
      draft.clear();
      uploads.clear();
      box.answers = null;
    }
    if (direct || mode == SendMode.steer && !queue) return _post(item, mode);
    box.items.insert(
      answers == null
          ? box.items.length
          : _outgoing == null
          ? 0
          : 1,
      item,
    );
    notifyListeners();
    await _save();
    pump();
  }

  Future<void> sendFirst(Draft first, List<UploadFile> files) {
    draft.setDraft(first);
    uploads.files.addAll(files);
    box.files = [...files];
    return _post(
      Queued(
        id: newRequestId(),
        direct: true,
        text: first.text,
        files: files,
        partners: first.partners,
        mentions: first.mentions,
      ),
      SendMode.send,
    );
  }

  Future<void> confirm() async {
    // 短断线后，握手到订阅追平之间也不闪“未同步”。
    _resuming = _unsubscribe != null && loadFailure == null && computer?.showRunning == true;
    for (final reply in _replies.values) {
      unawaited(reply.confirm());
    }
    if (older == OlderPage.loading) unawaited(_fetchOlder());
    if (interrupted && _available && !_delivering && _supported(_outgoing!)) {
      await _deliver(_outgoing!);
    } else {
      pump();
    }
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

  bool get _ready =>
      live && (_unsubscribe == null || _caughtUp) && !_client.paused && _client.transport != null && _available;

  bool _supported(Queued item) =>
      (item.sent is! Handoff || (item.sent as Handoff).remote == null || computer!.supportsRemotes) &&
      (item.files.isEmpty || uploads.supported) &&
      supportsMentions(_client, item.partners, item.mentions, computer?.host.deviceId) &&
      (item.sent != null || computer?.resourceIssue(item.mentions) == null) &&
      (item.sent is! SteerTurn || !item.needsSteerReferences || _client.supports((f) => f.steerReferences));

  /// 先核对在途请求。响应早于 TurnStarted 时不能拿上一轮的结束状态推进下一条。
  void pump({bool resume = false}) {
    if (_awaitTurn != null && timeline?.hasTurn(_awaitTurn!) == true) _awaitTurn = null;
    if (box.items.isEmpty || _delivering || !_ready) return;
    if (_outgoing case final item?) {
      if (_supported(item)) unawaited(_deliver(item));
      return;
    }
    if (!_listed && !resume) return;
    if (resume && (running || _awaitTurn != null)) {
      box.paused = false;
      unawaited(_save());
      notifyListeners();
      return;
    }
    if (box.paused && !resume || running || _awaitTurn != null || _retry?.isActive == true) return;
    final open = timeline!.openBatch?.id;
    final next = box.items.where((item) => open == null || item.answers != null || item.skips == open).firstOrNull;
    if (next == null || !_supported(next) || next.answers == null && timeline!.waitingIds.any((id) => id != open)) {
      return;
    }
    if (!resume && timeline!.lastEnd?.status != EndStatus.completed) {
      box.paused = true;
      unawaited(_save());
      notifyListeners();
      return;
    }
    box.paused = false;
    unawaited(_post(next, SendMode.send));
  }

  bool canPost(Queued item) => !switching && _ready && box.items.contains(item) && _supported(item);

  void sendNow(Queued item) {
    if (!canPost(item)) return;
    final how = mode(item.text, item.needsSteerReferences, startsTodo: item.startsTodo);
    if (how != SendMode.queue) unawaited(_post(item, how));
  }

  void remove(Queued item, {bool edit = false}) {
    // 换 Agent 期间输入框里的正等着发出，这时退回会并成一条。
    if (edit && switching) return;
    if (item.sent != null || !box.items.remove(item)) return;
    if (edit) {
      // 空闲时直接发送的内容还占着输入框。先转到托盘里等确认，避免确认时清掉退回的文字。
      if (_outgoing case final pending? when pending.direct) {
        pending.direct = false;
        draft.clear();
        uploads.clear([for (final file in pending.files) file.id]);
      }
      _restore(item, editing: true);
    }
    if (item.answers != null && !edit) {
      if (identical(batch.value, item.answers)) batch.value = null;
      if (identical(_sentBatch, item.answers)) _sentBatch = null;
    }
    if (box.items.isEmpty) box.paused = false;
    failure = null;
    unawaited(_save());
    notifyListeners();
    pump();
  }

  void _restore(Queued item, {bool editing = false}) {
    final answers = item.answers;
    final stillOpen = answers != null && answers.itemId == timeline?.openBatch?.id;
    if (stillOpen) {
      batch.value = box.answers = answers;
    }
    if (identical(_sentBatch, answers) && stillOpen) _sentBatch = null;
    final prefix = [
      if (answers != null && !stillOpen)
        for (final pick in answers.picks)
          if (pick.text.isNotEmpty) pick.text,
    ].join('\n');
    final restored = [if (prefix.isNotEmpty) prefix, if (item.text.isNotEmpty) item.text].join('\n');
    draft.mentions = [
      for (final ref in item.mentions) ref.shifted(prefix.isEmpty ? 0 : prefix.length + 1),
      for (final ref in draft.mentions)
        if (!item.mentions.any(ref.same)) ref.shifted(restored.isEmpty ? 0 : restored.length + 1),
    ];
    draft.partners = [...item.partners, ...draft.partners.where((p) => !item.partners.any((ref) => ref.id == p.id))];
    draft.text = [if (restored.isNotEmpty) restored, if (draft.text.isNotEmpty) draft.text].join('\n');
    uploads.files.insertAll(0, item.files);
    box.files = uploads.savedFiles;
    // 重启后取回的文字附件要重新确认电脑上还有没有。
    unawaited(uploads.resume());
    final current = session;
    if ((editing || _nextConfig == null) &&
        current != null &&
        item.runtimeId == current.runtimeId &&
        item.peerId == current.remote?.peerId &&
        item.config != null) {
      configure(current, item.config!);
    }
  }

  Future<bool> _save() async {
    if (box.items.isEmpty && _viewers == 0) _detach();
    try {
      await _drafts?.save();
      return true;
    } on Exception {
      box.paused = true;
      failure = const ActionFailure(storage: true);
      notifyListeners();
      return false;
    }
  }

  Future<void> _post(Queued item, SendMode how) {
    box.items.remove(item);
    box.items.insert(0, item);
    item.sent = item.command(
      sessionId,
      how == SendMode.steer ? timeline!.activeTurnId : null,
      session?.runtimeId ?? _nextRuntimeId,
      deviceId: computer?.host.deviceId,
      peer: session?.remote?.peerId,
      questionSkipping: supportsSkipping,
    );
    return _deliver(item, posting: true);
  }

  Future<void> _deliver(Queued item, {bool posting = false}) async {
    if (_delivering) return;
    _delivering = true;
    final command = item.sent!;
    final before = session?.config;
    Session? target;
    interrupted = false;
    failure = null;
    notifyListeners();
    try {
      if (posting && _drafts != null && !await _save()) {
        if (item.direct) box.items.remove(item);
        item.sent = null;
        return;
      }
      if (!_following || _client.paused || !_supported(item)) {
        interrupted = true;
        return;
      }
      if (command is Handoff) {
        final result = await _client.request<Session>(command, requestId: item.id);
        if (!computer!.all().contains(computer)) return;
        if (result.runtimeId != command.toRuntimeId ||
            result.remote?.peerId != command.remote?.peerId ||
            result.id == sessionId && !inPlace) {
          throw const FormatException('Unexpected handoff target');
        }
        target = result;
      } else {
        // 旧队列和待核对的原命令也要守住上限。
        final text = command is SendTurn ? command.text : (command as SteerTurn).text;
        if (isLongText(text)) throw const RequestFailed(CommandError(code: 'FrameTooLarge', message: 'Text too long'));
        final result = await _client.request<CommandResult>(command, requestId: item.id);
        box.items.remove(item);
        if (item.card case final card?) _askSent.add((card: card, text: item.text));
        if (item.direct) {
          draft.clear();
          uploads.clear([for (final file in item.files) file.id]);
          box.answers = null;
        }
        if (command case SendTurn(:final config?)) {
          _configured = identical(config, _nextConfig);
          if (item.direct ||
              before?.modelId != config.modelId ||
              before?.permissionMode != config.permissionMode ||
              before?.planMode != config.planMode ||
              !mapEquals(before?.options, config.options)) {
            onConfigured?.call(config);
          }
        }
        if (command is SendTurn &&
            result is Turn &&
            result.status == ExecutionStatus.running &&
            timeline?.hasTurn(result.id) == false) {
          _awaitTurn = result.id;
        }
      }
    } on Disconnected {
      interrupted = true;
      return;
    } on RequestFailed catch (error) {
      _refused(item, error);
    } on FormatException {
      _refused(item, null);
    } finally {
      _delivering = false;
      if (box.items.isEmpty) box.paused = false;
      if (target == null) notifyListeners();
    }
    if (target != null) return _continueWith(target, item, command as Handoff);
    await _save();
    pump();
  }

  /// 收到交接结果后用新的 ID 发第一句。保存第一句时一并移除交接请求。
  Future<void> _continueWith(Session target, Queued item, Handoff command) {
    final host = computer!;
    final open = handoff.open;
    handoff.clear();
    _nextConfig = null;
    box.items.remove(item);
    host.putSession(target);
    if (target.id == sessionId) {
      return _post(
        Queued(
          id: newRequestId(),
          direct: true,
          text: item.text,
          files: item.files,
          mentions: item.mentions,
          partners: item.partners,
          answers: item.answers,
          skips: item.skips,
        ),
        SendMode.send,
      );
    }
    if (session?.delegatedFrom == null) {
      host.choices.remember(host.host.id, command.toRuntimeId, command.config!, remote: command.remote);
    }
    draft.clear();
    uploads.clear([for (final file in item.files) file.id]);
    final sent = host.conversation(target.id).sendFirst((
      text: item.text,
      partners: item.partners,
      mentions: item.mentions,
    ), item.files);
    if (_viewers == 0 && box.items.isEmpty) _detach();
    notifyListeners();
    open?.call(target);
    return sent;
  }

  void _refused(Queued item, RequestFailed? error) {
    final issue = item.sent is Handoff ? null : computer?.resourceFailure(item.mentions, error?.error);
    final steering = item.sent is SteerTurn;
    final uncertain =
        error == null ||
        error.isCode('RequestConflict') ||
        steering && (error.isCode('SteerUnconfirmed') || error.isCode('InternalError'));
    final busy = !steering && error != null && (error.isCode('TurnBusy') || error.isCode('SessionBusy'));
    item.sent = null;
    if (item.direct ||
        uncertain ||
        ['AttachmentNotFound', 'TooLarge', 'FrameTooLarge'].any(error.isCode) ||
        item.answers != null && ['NotPending', 'NotFound', 'InvalidArguments'].any(error.isCode)) {
      box.items.remove(item);
      // 回复卡还留着填写的内容，送达不明时不把回答并入输入框草稿。
      if (!item.direct && item.card == null) _restore(item);
      _unlockBatch();
      box.paused = box.items.isNotEmpty;
    } else if (busy) {
      _retry = Timer(const Duration(seconds: 1), pump);
      return;
    } else if (!steering || issue != null) {
      box.paused = true;
    } else if (error.isCode('TurnNotActive')) {
      return;
    }
    failure = ActionFailure(
      error: error?.error,
      resource: issue,
      unconfirmed: uncertain,
      mentions: item.partners.isNotEmpty,
      queued: steering && box.items.contains(item),
    );
  }

  /// 没发成，回答可以再改。卡片已经更新过时留着交上去的，恢复等待后填回来。
  void _unlockBatch() {
    if (batch.value != null) _sentBatch = null;
  }
}
