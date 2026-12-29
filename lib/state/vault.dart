import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, setEquals;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/identity.dart';
import 'local_file.dart';
import 'message_input.dart';

/// 已配对的电脑。[publicKey] 是信任的依据，名称、地址和 relay 只用于显示和连接。
class PairedHost {
  const PairedHost({
    required this.deviceId,
    required this.name,
    this.icon,
    required this.publicKey,
    required this.addresses,
    this.tailscaleAddress,
    this.assist,
    this.relay,
  });

  factory PairedHost.fromJson(Map<String, Object?> json) => PairedHost(
    deviceId: json['deviceId']! as String,
    name: json['name']! as String,
    icon: json['icon'] == null ? null : DisplayIcon.fromJson(json['icon']),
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
  final DisplayIcon? icon;
  final Uint8List publicKey;
  final List<String> addresses;
  final String? tailscaleAddress;
  final HostAssist? assist;

  /// 其中的 `routeId` 不显示，也不写日志。
  final HostRelay? relay;

  /// 在本机列表里区分电脑。
  String get id => base64.encode(publicKey);

  PairedHost renamed(String name, {Nullable<DisplayIcon>? icon}) => PairedHost(
    deviceId: deviceId,
    name: name,
    icon: icon == null ? this.icon : icon.value,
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
        icon: icon,
        publicKey: publicKey,
        addresses: addresses,
        tailscaleAddress: tailscaleAddress,
        assist: assist,
        relay: relay,
      );

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'name': name,
    'icon': ?icon?.toJson(),
    'publicKey': id,
    'addresses': addresses,
    'tailscaleAddress': ?tailscaleAddress,
    'assist': ?assist?.toJson(),
    'relay': ?relay?.toJson(),
  };
}

/// 本机身份、已配对电脑、没发出的草稿、看过的结果、任务页的显示设置和外观，存放在系统的安全存储里。
///
/// 网页版可能开在公用电脑上，用户同意前全部只放在内存里，关闭或刷新页面就没有了。
class Vault {
  Vault({this.askFirst = false});

  /// [askFirst] 时要用户同意才保存。已经存着电脑，说明以前同意过。
  static Future<Vault> open({bool askFirst = kIsWeb}) async {
    final vault = Vault(askFirst: askFirst);
    if (askFirst && (await vault.hosts()).isEmpty) vault._memory = {};
    return vault;
  }

  final bool askFirst;

  /// 不为 null 时只写到这里。
  Map<String, String>? _memory;
  Uint8List? _background;

  /// 内容会不会留到下次打开。
  bool get keeps => _memory == null;

  /// 用户同意保存，连同已经在内存里的一起存下。
  Future<void> keep() async {
    final memory = _memory;
    if (memory == null) return;
    _memory = null;
    for (final MapEntry(:key, :value) in memory.entries) {
      await _storage.write(key: key, value: value);
    }
    if (_background case final image?) await writeLocal(_backgroundFile, image);
    _background = null;
  }

  /// 清空保存的内容，退回到只放在内存里。只用于 [askFirst]。
  Future<void> forget() async {
    if (!askFirst || !keeps) return;
    _background = await readLocal(_backgroundFile);
    _memory = await _storage.readAll();
    await _storage.deleteAll();
    await deleteLocal(_backgroundFile);
  }

  Future<String?> _read(String key) async => switch (_memory) {
    null => await _storage.read(key: key),
    final memory => memory[key],
  };

  Future<void> _write(String key, String value) async => switch (_memory) {
    null => await _storage.write(key: key, value: value),
    final memory => memory[key] = value,
  };

  static const _storage = FlutterSecureStorage();
  static const _secretKey = 'secret-key';
  static const _hosts = 'hosts';
  static const _drafts = 'drafts';
  static const _seen = 'seen';
  static const _view = 'view';
  static const _appearance = 'appearance';
  static const _choices = 'choices';
  static const _backgroundFile = 'background.jpg';

  Future<Identity> identity() async {
    if (await _read(_secretKey) case final saved?) return Identity(base64.decode(saved));
    final secretKey = generateSecretKey();
    await _write(_secretKey, base64.encode(secretKey));
    return Identity(secretKey);
  }

  Future<List<PairedHost>> hosts() async => _parseHosts(await _read(_hosts));

  /// 其他标签页保存后的电脑和这一页的 [current] 不同。这一页再保存就会盖掉它们，要先重新载入。
  Future<bool> outdated(Iterable<PairedHost> current) async {
    final saved = {for (final host in _parseHosts(await _storage.read(key: _hosts))) host.id};
    if (!keeps && saved.isEmpty) return false;
    return !setEquals(saved, {for (final host in current) host.id});
  }

  static List<PairedHost> _parseHosts(String? saved) => [
    for (final host in jsonDecode(saved ?? '[]') as List) PairedHost.fromJson(host as Map<String, Object?>),
  ];

  Future<void> saveHosts(List<PairedHost> hosts) => _write(_hosts, jsonEncode(hosts));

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

  Future<void> saveDrafts(Map<String, Map<String, Draft>> drafts) => _write(
    _drafts,
    jsonEncode(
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

  Future<Map<String, Map<String, Object>>> partnerDrafts() => _byHost('partner-drafts');

  Future<void> savePartnerDrafts(Map<String, Map<String, Object>> drafts) =>
      _write('partner-drafts', jsonEncode(drafts));

  /// 各台电脑上看过的结果，见 `Seen`。
  Future<Map<String, Map<String, String>>> seen() => _byHost(_seen);

  Future<void> saveSeen(Map<String, Map<String, String>> seen) => _write(_seen, jsonEncode(seen));

  /// 任务页的显示设置，见 `ViewSettings`。
  Future<Map<String, Object?>> view() => _object(_view);

  Future<void> saveView(Map<String, Object?> view) => _write(_view, jsonEncode(view));

  /// 见 `LastChoices`。
  Future<Map<String, Object?>> choices() => _object(_choices);

  Future<void> saveChoices(Map<String, Object?> choices) => _write(_choices, jsonEncode(choices));

  /// 只保存查看设备的显示选项和手动更新的公开价格，不保存请求记录。
  Future<Map<String, Object?>> usage() => _object('usage');

  Future<void> saveUsage(Map<String, Object?> settings) => _write('usage', jsonEncode(settings));

  /// 见 `Appearance`。
  Future<Map<String, Object?>> appearance() => _object(_appearance);

  Future<void> saveAppearance(Map<String, Object?> appearance) => _write(_appearance, jsonEncode(appearance));

  /// 背景图片，没有时为 null。单独存成文件。
  Future<Uint8List?> background() async => keeps ? readLocal(_backgroundFile) : _background;

  Future<void> saveBackground(Uint8List? jpeg) async {
    if (!keeps) {
      _background = jpeg;
    } else if (jpeg == null) {
      await deleteLocal(_backgroundFile);
    } else {
      await writeLocal(_backgroundFile, jpeg);
    }
  }

  Future<Map<String, Object?>> _object(String key) async =>
      jsonDecode(await _read(key) ?? '{}') as Map<String, Object?>;

  /// 按电脑和会话分开保存的内容。
  Future<Map<String, Map<String, T>>> _byHost<T>(String key) async {
    final saved = await _object(key);
    return saved.map((hostId, values) => MapEntry(hostId, Map.from(values! as Map)));
  }
}
