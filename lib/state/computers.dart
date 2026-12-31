import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/dial.dart';
import '../connection/identity.dart';
import '../connection/direct_assist.dart';
import 'android_update.dart';
import 'appearance.dart';
import 'computer.dart';
import 'content_cache.dart';
import 'drafts.dart';
import 'feedback.dart';
import 'last_choices.dart';
import 'seen.dart';
import 'tasks.dart';
import 'todos.dart';
import 'usage_hosts.dart';
import 'vault.dart';
import 'view_settings.dart';
import 'web_page.dart';

enum PairingFailure implements Exception {
  /// 链接不完整或格式不对。
  invalid,
  expired,
  used,

  /// 地址能连上但认证失败，通常是邀请已被新的替换，或电脑重启过。
  revoked,

  /// 电脑拒绝登记这台手机。
  refused,
  incompatible,
  unreachable,
  relayUnreachable,
  relayLimited,
  relayUnsupported,

  /// relay 能连上，但电脑不在线。
  offline,

  /// 网页版连不了局域网地址，邀请里又没有中继。
  needsRelay,
}

/// 这台手机配对过的所有电脑。
class Computers extends ChangeNotifier {
  Computers._(
    this.vault,
    this._identity,
    this._drafts,
    this.todoOutbox,
    this._partnerDrafts,
    this._roleDrafts,
    this._terminals,
    this._seen,
    this._choices,
    this.view,
    this.appearance,
    this.updates,
    List<PairedHost> hosts,
  ) {
    todoOutbox.addListener(notifyListeners);
    view.addListener(notifyListeners);
    all = [for (final host in hosts) _track(host)];
    onSavedElsewhere(() async {
      if (await vault.outdated([for (final computer in all) computer.host]) || await _drafts.outdated()) reloadPage();
    });
  }

  static Future<Computers> load({bool askToSave = kIsWeb}) async {
    final vault = await Vault.open(askFirst: askToSave);
    final computers = Computers._(
      vault,
      await vault.identity(),
      await Drafts.load(vault),
      await TodoOutbox.load(vault),
      await vault.partnerDrafts(),
      await vault.roleDrafts(),
      await vault.terminals(),
      await Seen.load(vault),
      await LastChoices.load(vault),
      await ViewSettings.load(vault),
      await Appearance.load(vault),
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android ? AndroidUpdates(vault, await vault.updates()) : null,
      await vault.hosts(),
    );
    await Future.wait(computers.all.map((computer) => computer.start()));
    return computers;
  }

  final Vault vault;
  late final usage = UsageHosts(vault);
  final AndroidUpdates? updates;
  final Identity _identity;
  final Drafts _drafts;
  final TodoOutbox todoOutbox;

  List<Computer> get todoHosts => shown.where((c) => c.canRecordTodo).toList();

  Iterable<PendingTodo> get pendingTodos => todoOutbox.items.where(
    (item) => picked == null || picked!.host.id == item.host || !all.any((c) => c.host.id == item.host),
  );

  Iterable<PendingNote> get pendingNotes => todoOutbox.notes.where(
    (item) => picked == null || picked!.host.id == item.host || !all.any((c) => c.host.id == item.host),
  );

  bool get showWorkbench =>
      pendingNotes.isNotEmpty || shown.any((c) => c.canRecordTodo || c.workbenchOutdated) || pendingTodos.isNotEmpty;
  final Seen _seen;
  final LastChoices _choices;

  final Map<String, Map<String, Object>> _terminals;

  /// 只保存电脑发来的终端标识和选中项。输入、输出和标题都不落盘。
  Object? terminals(Computer computer, String session) => _terminals[computer.host.id]?[session];

  void saveTerminals(Computer computer, String session, List<String> ids, int active) {
    if (!all.contains(computer)) return;
    final tabs = _terminals[computer.host.id] ??= {};
    if (ids.isEmpty) {
      tabs.remove(session);
    } else {
      tabs[session] = {'ids': ids, 'active': active};
    }
    unawaited(vault.saveTerminals(_terminals));
  }

  final Map<String, Map<String, Object>> _roleDrafts;

  /// 连同编辑时的原文一起存，离开后其他设备改了也能发现。
  ({String text, String? base})? roleDraft(Computer computer, String id) {
    final draft = _roleDrafts[computer.host.id]?[id] as Map?;
    return draft == null ? null : (text: draft['text'] as String, base: draft['base'] as String?);
  }

  void setRoleDraft(Computer computer, String id, String? text, {String? base}) {
    if (!all.contains(computer) || roleDraft(computer, id) == (text == null ? null : (text: text, base: base))) return;
    final drafts = _roleDrafts[computer.host.id] ??= {};
    if (text == null) {
      drafts.remove(id);
    } else {
      drafts[id] = {'text': text, 'base': ?base};
    }
    unawaited(vault.saveRoleDrafts(_roleDrafts));
  }

  /// 按电脑和搭档保留没保存的内容。空键留给新建页。
  final Map<String, Map<String, Object>> _partnerDrafts;

  Partner? partnerDraft(Computer computer, String? id) {
    final saved = _partnerDrafts[computer.host.id]?[id ?? ''];
    return saved == null ? null : Partner.fromJson(saved);
  }

  void setPartnerDraft(Computer computer, String? id, Partner? draft) {
    final drafts = _partnerDrafts[computer.host.id] ??= {};
    if (draft == null) {
      if (drafts.remove(id ?? '') == null) return;
    } else {
      drafts[id ?? ''] = draft.toJson();
    }
    unawaited(vault.savePartnerDrafts(_partnerDrafts));
  }

  /// 任务页的显示设置，改动时也会通知。
  final ViewSettings view;

  /// 这台手机上的外观，改动时由 App 自己换主题，不在这里通知。
  final Appearance appearance;

  /// 未提交的反馈草稿，仅保留在内存里，不落盘。
  final feedback = FeedbackStore();
  final _deleted = StreamController<(Computer, Set<String>)>.broadcast();
  final _deletedSubs = <Computer, StreamSubscription<Set<String>>>{};
  Stream<(Computer, Set<String>)> get deletedSessions => _deleted.stream;
  late List<Computer> all;

  /// 用户选了只显示的那一台，为 null 时显示全部。
  Computer? get picked => all.where((computer) => computer.host.id == view.computer).firstOrNull;

  /// 界面里按电脑列出内容时用的电脑，设置里仍用 [all]。没显示的照常连接。
  List<Computer> get shown => switch (picked) {
    null => all,
    final computer => [computer],
  };

  /// 所有电脑上的对话，只列出 [shown] 上的。
  Tasks tasks() => Tasks(all, shown: shown);

  /// App 在后台。这时配对完成的电脑也不做心跳。
  bool _paused = false;

  /// 用邀请链接配对，成功后保存并连接。失败时抛出 [PairingFailure]。
  ///
  /// [keep] 表示用户同意存到这个浏览器里，只在 [Vault.keeps] 为否时有用。
  Future<Computer> pair(String text, {bool keep = false}) async {
    final PairingLink link;
    try {
      link = PairingLink.parse(text.trim());
    } on FormatException {
      throw PairingFailure.invalid;
    }
    if (!canDialLan && link.relay == null) throw PairingFailure.needsRelay;
    final PairedHost host;
    try {
      host = await _greet(link);
    } on ConnectionRejected catch (error) {
      throw switch (error.reason) {
        ConnectionRejectReason.pairingExpired => PairingFailure.expired,
        ConnectionRejectReason.pairingUsed => PairingFailure.used,
        ConnectionRejectReason.unknownClient => PairingFailure.refused,
        ConnectionRejectReason.version => PairingFailure.incompatible,
      };
    } on DialFailure catch (error) {
      throw switch (error) {
        DialFailure.handshake => PairingFailure.revoked,
        DialFailure.unreachable => PairingFailure.unreachable,
        DialFailure.relayUnreachable => PairingFailure.relayUnreachable,
        DialFailure.relayLimited => PairingFailure.relayLimited,
        DialFailure.relayUnsupported => PairingFailure.relayUnsupported,
        DialFailure.offline => PairingFailure.offline,
      };
    }
    // 同一台电脑重新配对时沿用原来的，没发出的内容和待核对的请求都在里面。
    final known = all.where((computer) => computer.host.id == host.id).firstOrNull;
    final paired = known ?? _track(host);
    if (known == null) {
      all = [...all, paired];
      paired.client.start();
      if (_paused) paired.pause();
    } else {
      known.repaired(host);
    }
    if (keep && !vault.keeps) {
      await vault.keep();
      for (final computer in all) {
        computer.cache.changed();
      }
    }
    await _save();
    notifyListeners();
    return paired;
  }

  /// 并行准备直连和中继的信令，逐条握手，都失败再试业务通道。握手成功就算配对完成，不等打洞。
  ///
  /// 电脑收到首包就算用掉邀请。答复丢失后换到另一条路，会得到“已用过”，但电脑已经记住这台手机，
  /// 所以再用手机的身份连一次，能连上就是配对成功。
  Future<PairedHost> _greet(PairingLink link) async {
    final relay = switch (link.relay) {
      null => null,
      PairingRelay(:final url, :final routeId) => HostRelay(url: url, routeId: routeId),
    };
    PairedHost saved(HostHello hello) => PairedHost(
      deviceId: hello.deviceId,
      name: hello.name,
      publicKey: link.publicKey,
      addresses: link.addresses,
      relay: relay,
    );
    ClientHandshake reconnect() => _identity.reconnect(link.deviceId, link.publicKey);
    ClientHandshake invitation() => ClientHandshake.pair(link, hello: _identity.hello, secretKey: _identity.secretKey);
    Future<PairedHost> attempt({required bool known}) async {
      final authenticate = known ? reconnect : invitation;
      if (relay == null) {
        final (hello, socket) = await dial(link.addresses, authenticate);
        socket.close();
        return saved(hello);
      }
      try {
        return saved(await pairOverSignal(authenticate, relay, addresses: canDialLan ? link.addresses : const []));
      } on ConnectionRejected {
        rethrow;
      } on Exception catch (error) {
        if (error == DialFailure.relayLimited) rethrow;
      }
      final (hello, socket) = await dial(const [], authenticate, relay: relay);
      socket.close();
      return saved(hello);
    }

    try {
      return await attempt(known: false);
    } on ConnectionRejected catch (error) {
      if (error.reason != ConnectionRejectReason.pairingUsed) rethrow;
      try {
        return await attempt(known: true);
      } on ConnectionRejected {
        throw error;
      }
    }
  }

  /// 只删除手机上的记录，断开连接，普通草稿随之删除，队列保留。电脑上的配对要在电脑上撤销。
  Future<void> remove(Computer computer) async {
    all = [...all]..remove(computer);
    unawaited(_deletedSubs.remove(computer)?.cancel());
    final removed = Future.wait([computer.cache.remove(), usage.remove(computer.host.id)]);
    computer.dispose();
    _drafts.forget(computer.host.id);
    if (_terminals.remove(computer.host.id) != null) await vault.saveTerminals(_terminals);
    if (_roleDrafts.remove(computer.host.id) != null) await vault.saveRoleDrafts(_roleDrafts);
    _seen.forget(computer.host.id);
    if (_partnerDrafts.remove(computer.host.id) != null) await vault.savePartnerDrafts(_partnerDrafts);
    if (view.computer == computer.host.id) view.computer = null;
    notifyListeners();
    await _save();
    await removed;
    if (all.isEmpty) await vault.forget();
  }

  /// App 重新获得焦点时调用。
  void retryNow() {
    for (final computer in all) {
      computer.client.retryNow();
    }
  }

  /// 手机的网络变化时调用，可以连续多次。
  void networkChanged() {
    for (final computer in all) {
      computer.client.networkChanged();
    }
  }

  /// App 切到后台和重新可见时调用，停掉和恢复拨号与心跳，切走前存好草稿。
  void pause() {
    _paused = true;
    _drafts.flush();
    for (final computer in all) {
      computer.pause();
    }
  }

  void resume() {
    _paused = false;
    for (final computer in all) {
      computer.resume();
    }
  }

  @override
  void dispose() {
    todoOutbox.removeListener(notifyListeners);
    updates?.dispose();
    for (final sub in _deletedSubs.values) {
      unawaited(sub.cancel());
    }
    _deletedSubs.clear();
    unawaited(_deleted.close());
    usage.dispose();
    for (final computer in all) {
      computer.dispose();
    }
    _drafts.flush();
    super.dispose();
  }

  void _clearDeleted(Computer computer, Set<String> ids) {
    final hostId = computer.host.id;
    var roleChanged = false;
    var termChanged = false;
    if (_roleDrafts[hostId] case final map?) {
      for (final id in ids) {
        if (map.remove(id) != null) roleChanged = true;
      }
      if (map.isEmpty) _roleDrafts.remove(hostId);
    }
    if (_terminals[hostId] case final map?) {
      for (final id in ids) {
        if (map.remove(id) != null) termChanged = true;
      }
      if (map.isEmpty) _terminals.remove(hostId);
    }
    if (roleChanged) unawaited(vault.saveRoleDrafts(_roleDrafts));
    if (termChanged) unawaited(vault.saveTerminals(_terminals));
    if (!_deleted.isClosed) _deleted.add((computer, ids));
  }

  Computer _track(PairedHost host) {
    final computer =
        Computer(
          host,
          _identity,
          _drafts,
          _seen,
          _choices,
          ContentCache(vault, host),
          onHostChanged: _save,
          all: () => all,
        )..addListener(() {
          _alignGroups();
          notifyListeners();
        });
    computer.onTodosReady = () => todoOutbox.send(computer);
    _deletedSubs[computer] = computer.deletedSessions.listen((ids) => _clearDeleted(computer, ids));
    return computer;
  }

  /// 给项目分组或对话分组改名，[name] 为 null 时解散。成员可能都已移除或归档，所以发给每一台已连接的电脑。
  Future<void> updateGroup(UpdateGroupList list, String groupId, String? name) => Future.wait([
    for (final computer in all)
      if (computer.organizable) _updateGroup(computer, list, groupId, name),
  ]);

  /// 改名时离线的电脑还是旧名字，读到它的列表后改正。没改成时，下次有列表更新再试。
  void _alignGroups() {
    final lists = [
      for (final computer in all) ...[computer.projects, computer.sessions],
    ];
    if (listEquals(lists, _aligned)) return;
    _aligned = lists;
    for (final list in UpdateGroupList.values) {
      final loaded = all.where((computer) => !computer.cached(list));
      final groups = savedGroups(loaded, list);
      for (final computer in loaded) {
        if (!computer.organizable) continue;
        final outdated = {
          for (final SavedGroup(:id, :name) in computer.groupsIn(list))
            if (name != groups[id]!.name) id,
        };
        for (final id in outdated) {
          _updateGroup(computer, list, id, groups[id]!.name).ignore();
        }
      }
    }
  }

  /// 上次核对分组名字时各台电脑的项目和会话列表。
  List<Object?>? _aligned;

  static Future<void> _updateGroup(Computer computer, UpdateGroupList list, String groupId, String? name) =>
      computer.client.request<Ok>(UpdateGroup(list: list, groupId: groupId, name: Nullable(name)));

  Future<void> _save() => vault.saveHosts([for (final computer in all) computer.host]);
}
