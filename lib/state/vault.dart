import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/identity.dart';
import 'message_input.dart';

/// 已配对的电脑。[publicKey] 是信任的依据，名称、地址和 relay 只用于显示和连接。
class PairedHost {
  const PairedHost({
    required this.deviceId,
    required this.name,
    required this.publicKey,
    required this.addresses,
    this.tailscaleAddress,
    this.assist,
    this.relay,
  });

  factory PairedHost.fromJson(Map<String, Object?> json) => PairedHost(
    deviceId: json['deviceId']! as String,
    name: json['name']! as String,
    publicKey: base64.decode(json['publicKey']! as String),
    addresses: (json['addresses']! as List).cast(),
    tailscaleAddress: json['tailscaleAddress'] as String?,
    assist: switch (json['assist']) {
      null => null,
      final assist => HostAssist.fromJson(assist),
    },
    relay: switch (json['relay']) {
      null => null,
      final relay => HostRelay.fromJson(relay),
    },
  );

  final String deviceId;
  final String name;
  final Uint8List publicKey;
  final List<String> addresses;
  final String? tailscaleAddress;
  final HostAssist? assist;

  /// 其中的 `routeId` 不显示，也不写日志。
  final HostRelay? relay;

  /// 在本机列表里区分电脑。
  String get id => base64.encode(publicKey);

  PairedHost renamed(String name) => PairedHost(
    deviceId: deviceId,
    name: name,
    publicKey: publicKey,
    addresses: addresses,
    tailscaleAddress: tailscaleAddress,
    assist: assist,
    relay: relay,
  );

  PairedHost moved(List<String> addresses, HostRelay? relay, {String? tailscaleAddress, HostAssist? assist}) =>
      PairedHost(
        deviceId: deviceId,
        name: name,
        publicKey: publicKey,
        addresses: addresses,
        tailscaleAddress: tailscaleAddress,
        assist: assist,
        relay: relay,
      );

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'name': name,
    'publicKey': id,
    'addresses': addresses,
    'tailscaleAddress': ?tailscaleAddress,
    'assist': ?assist?.toJson(),
    'relay': ?relay?.toJson(),
  };
}

/// 本机身份、已配对电脑、没发出的草稿、看过的结果、任务页的显示设置和外观，存放在系统的安全存储里。
class Vault {
  static const _storage = FlutterSecureStorage();
  static const _secretKey = 'secret-key';
  static const _hosts = 'hosts';
  static const _drafts = 'drafts';
  static const _seen = 'seen';
  static const _view = 'view';
  static const _appearance = 'appearance';
  static const _choices = 'choices';

  Future<Identity> identity() async {
    if (await _storage.read(key: _secretKey) case final saved?) return Identity(base64.decode(saved));
    final secretKey = generateSecretKey();
    await _storage.write(key: _secretKey, value: base64.encode(secretKey));
    return Identity(secretKey);
  }

  Future<List<PairedHost>> hosts() async {
    final saved = await _storage.read(key: _hosts);
    return [for (final host in jsonDecode(saved ?? '[]') as List) PairedHost.fromJson(host as Map<String, Object?>)];
  }

  Future<void> saveHosts(List<PairedHost> hosts) => _storage.write(key: _hosts, value: jsonEncode(hosts));

  /// 各台电脑的草稿，见 `Drafts`。没有 @ 搭档的只存文字。
  Future<Map<String, Map<String, Draft>>> drafts() async {
    final saved = await _byHost<Object>(_drafts);
    return saved.map((hostId, drafts) => MapEntry(hostId, drafts.map((id, draft) => MapEntry(id, _draft(draft)))));
  }

  static Draft _draft(Object saved) => switch (saved) {
    {'text': final String text, 'partners': final List<Object?> partners} => (
      text: text,
      partners: [for (final partner in partners) PartnerRef.fromJson(partner)],
    ),
    _ => (text: saved as String, partners: const []),
  };

  Future<void> saveDrafts(Map<String, Map<String, Draft>> drafts) => _storage.write(
    key: _drafts,
    value: jsonEncode(
      drafts,
      toEncodable: (draft) {
        final (:text, :partners) = draft as Draft;
        return partners.isEmpty
            ? text
            : {
                'text': text,
                'partners': [for (final partner in partners) partner.toJson()],
              };
      },
    ),
  );

  /// 各台电脑上看过的结果，见 `Seen`。
  Future<Map<String, Map<String, String>>> seen() => _byHost(_seen);

  Future<void> saveSeen(Map<String, Map<String, String>> seen) => _storage.write(key: _seen, value: jsonEncode(seen));

  /// 任务页的显示设置，见 `ViewSettings`。
  Future<Map<String, Object?>> view() => _object(_view);

  Future<void> saveView(Map<String, Object?> view) => _storage.write(key: _view, value: jsonEncode(view));

  /// 见 `LastChoices`。
  Future<Map<String, Object?>> choices() => _object(_choices);

  Future<void> saveChoices(Map<String, Object?> choices) => _storage.write(key: _choices, value: jsonEncode(choices));

  /// 只保存查看设备的显示选项和手动更新的公开价格，不保存请求记录。
  Future<Map<String, Object?>> usage() => _object('usage');

  Future<void> saveUsage(Map<String, Object?> settings) => _storage.write(key: 'usage', value: jsonEncode(settings));

  /// 见 `Appearance`。
  Future<Map<String, Object?>> appearance() => _object(_appearance);

  Future<void> saveAppearance(Map<String, Object?> appearance) =>
      _storage.write(key: _appearance, value: jsonEncode(appearance));

  static Future<Map<String, Object?>> _object(String key) async =>
      jsonDecode(await _storage.read(key: key) ?? '{}') as Map<String, Object?>;

  /// 按电脑和会话分开保存的内容。
  static Future<Map<String, Map<String, T>>> _byHost<T>(String key) async {
    final saved = await _object(key);
    return saved.map((hostId, values) => MapEntry(hostId, Map.from(values! as Map)));
  }
}
