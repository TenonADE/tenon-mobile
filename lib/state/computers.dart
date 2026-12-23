import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/dial.dart';
import '../connection/identity.dart';
import 'computer.dart';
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
  Computers._(this._vault, this._identity, List<PairedHost> hosts) {
    all = [for (final host in hosts) _track(host)];
  }

  static Future<Computers> load() async {
    final vault = Vault();
    return Computers._(vault, await vault.identity(), await vault.hosts());
  }

  final Vault _vault;
  final Identity _identity;
  late List<Computer> all;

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
    // 同一台电脑重新配对时替换旧记录。
    final kept = all.where((computer) => computer.host.id != host.id).toList();
    for (final computer in all) {
      if (!kept.contains(computer)) computer.dispose();
    }
    all = [...kept, _track(host)];
    await _save();
    notifyListeners();
  }

  /// App 回到前台时调用。
  void retryNow() {
    for (final computer in all) {
      computer.client.retryNow();
    }
  }

  @override
  void dispose() {
    for (final computer in all) {
      computer.dispose();
    }
    super.dispose();
  }

  Computer _track(PairedHost host) =>
      Computer(host, _identity, onRenamed: _save, nameOf: _nameOf)..addListener(notifyListeners);

  Future<void> _save() => _vault.saveHosts([for (final computer in all) computer.host]);
}
