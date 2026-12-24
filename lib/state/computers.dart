import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/dial.dart';
import '../connection/identity.dart';
import 'computer.dart';
import 'drafts.dart';
import 'vault.dart';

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
}

/// 这台手机配对过的所有电脑。
class Computers extends ChangeNotifier {
  Computers._(this._vault, this._identity, this._drafts, List<PairedHost> hosts) {
    all = [for (final host in hosts) _track(host)];
  }

  static Future<Computers> load() async {
    final vault = Vault();
    return Computers._(vault, await vault.identity(), await Drafts.load(vault), await vault.hosts());
  }

  final Vault _vault;
  final Identity _identity;
  final Drafts _drafts;
  late List<Computer> all;

  /// App 在后台。这时配对完成的电脑也不做心跳。
  bool _paused = false;

  String? _nameOf(String peerId) => all
      .where((computer) => base64Url.encode(computer.host.publicKey).replaceAll('=', '') == peerId)
      .firstOrNull
      ?.host
      .name;

  /// 用邀请链接配对，成功后保存并连接。失败时抛出 [PairingFailure]。
  Future<void> pair(String text) async {
    final PairingLink link;
    try {
      link = PairingLink.parse(text.trim());
    } on FormatException {
      throw PairingFailure.invalid;
    }
    final PairedHost host;
    try {
      final (hello, connection) = await dial(
        link.addresses,
        () => ClientHandshake.pair(link, hello: _identity.hello, secretKey: _identity.secretKey),
      );
      connection.close();
      host = PairedHost(
        deviceId: hello.deviceId,
        name: hello.name,
        publicKey: link.publicKey,
        addresses: link.addresses,
      );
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
      };
    }
    // 同一台电脑重新配对时沿用原来的，没发出的内容和待核对的请求都在里面。
    final known = all.where((computer) => computer.host.id == host.id).firstOrNull;
    if (known == null) {
      all = [...all, _track(host)];
    } else {
      known.repaired(host);
    }
    await _save();
    notifyListeners();
  }

  /// 只删除手机上的记录，断开连接，没发出的内容一起丢弃。电脑上的配对要在电脑上撤销。
  Future<void> remove(Computer computer) async {
    all = [...all]..remove(computer);
    computer.dispose();
    _drafts.forget(computer.host.id);
    notifyListeners();
    await _save();
  }

  /// App 回到前台时调用。
  void retryNow() {
    for (final computer in all) {
      computer.client.retryNow();
    }
  }

  /// App 切到后台和重新可见时调用，停掉和恢复心跳，切走前存好草稿。
  void pause() {
    _paused = true;
    _drafts.flush();
    for (final computer in all) {
      computer.client.pause();
    }
  }

  void resume() {
    _paused = false;
    for (final computer in all) {
      computer.client.resume();
    }
  }

  @override
  void dispose() {
    for (final computer in all) {
      computer.dispose();
    }
    _drafts.flush();
    super.dispose();
  }

  Computer _track(PairedHost host) {
    final computer = Computer(host, _identity, _drafts, onRenamed: _save, nameOf: _nameOf)
      ..addListener(notifyListeners);
    if (_paused) computer.client.pause();
    return computer;
  }

  Future<void> _save() => _vault.saveHosts([for (final computer in all) computer.host]);
}
