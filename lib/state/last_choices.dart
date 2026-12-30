import 'dart:async';

import 'package:tenon_protocol/tenon_protocol.dart';

import 'model_config.dart';
import 'vault.dart';

/// 各台电脑上次选择的项目父目录，和上次发消息时用的 Agent，以及每个 Agent 上次用的模型、深度和权限。只记在这台设备上，发出消息才记。
class LastChoices {
  LastChoices._(this._vault, Map<String, Object?> saved)
    : _parents = {...?(saved['parents'] as Map?)?.cast<String, String>()},
      _runtimes = {...?(saved['runtimes'] as Map?)?.cast<String, String>()},
      _peers = {...?(saved['peers'] as Map?)?.cast<String, String>()},
      _configs = {
        for (final MapEntry(:key, :value) in ((saved['configs'] as Map?) ?? const {}).entries)
          key as String: SessionConfig.fromJson(value),
      };

  static Future<LastChoices> load(Vault vault) async => LastChoices._(vault, await vault.choices());

  final Vault _vault;
  final Map<String, String> _parents;
  String? parentOf(String hostId) => _parents[hostId];

  void rememberParent(String hostId, String path) {
    _parents[hostId] = path;
    _save();
  }

  /// 各台电脑上次用的 Agent。
  final Map<String, String> _runtimes;

  final Map<String, String> _peers;
  String? peerOf(String hostId) => _peers[hostId];

  /// 同名的远端 Agent 按电脑区分。
  String _key(String id, String? peer) => peer == null ? id : '$peer/$id';

  final Map<String, SessionConfig> _configs;

  String? runtimeOf(String hostId) => _runtimes[hostId];

  /// 这个 Agent 上次用的整套配置。没记过权限时用 [fallback]，没记过模型就用它的默认模型。
  SessionConfig configOf(Runtime runtime, {RemoteTarget? remote, PermissionMode? fallback}) {
    final saved = _configs[_key(runtime.id, remote?.peerId)];
    return startConfig(
      runtime,
      SessionConfig(
        modelId: saved?.modelId,
        options: saved?.options,
        permissionMode: saved?.permissionMode ?? fallback,
        planMode: saved?.planMode,
      ),
    );
  }

  /// 只取上次的模型和选项，权限用 [permissionMode]。
  SessionConfig modelOf(Runtime runtime, {PermissionMode? permissionMode, RemoteTarget? remote}) {
    final SessionConfig(:modelId, :options) = configOf(runtime, remote: remote);
    return SessionConfig(modelId: modelId, options: options, permissionMode: permissionMode);
  }

  void remember(String hostId, String runtimeId, SessionConfig config, {RemoteTarget? remote}) {
    _runtimes[hostId] = runtimeId;
    if (remote == null) {
      _peers.remove(hostId);
    } else {
      _peers[hostId] = remote.peerId;
    }
    _configs[_key(runtimeId, remote?.peerId)] = config;
    _save();
  }

  void _save() {
    unawaited(
      _vault.saveChoices({
        'runtimes': _runtimes,
        if (_peers.isNotEmpty) 'peers': _peers,
        if (_parents.isNotEmpty) 'parents': _parents,
        'configs': _configs,
      }),
    );
  }
}
