import 'dart:async';

import 'package:tenon_protocol/tenon_protocol.dart';

import 'model_config.dart';
import 'vault.dart';

/// 上次发消息时用的 Agent，以及每个 Agent 上次用的模型、深度和放行方式。只记在这台设备上，发出消息才记。
class LastChoices {
  LastChoices._(this._vault, Map<String, Object?> saved)
    : _runtimes = {...?(saved['runtimes'] as Map?)?.cast<String, String>()},
      _configs = {
        for (final MapEntry(:key, :value) in ((saved['configs'] as Map?) ?? const {}).entries)
          key as String: SessionConfig.fromJson(value),
      };

  static Future<LastChoices> load(Vault vault) async => LastChoices._(vault, await vault.choices());

  final Vault _vault;

  /// 各台电脑上次用的 Agent。
  final Map<String, String> _runtimes;

  /// 键是 Runtime ID，里面带着所在的电脑，同一个 Agent 在不同电脑上分开记。
  final Map<String, SessionConfig> _configs;

  String? runtimeOf(String hostId) => _runtimes[hostId];

  /// 这个 Agent 上次用的整套配置。没记过时用它的默认模型。
  SessionConfig configOf(Runtime runtime) => startConfig(runtime, _configs[runtime.id] ?? const SessionConfig());

  /// 只取上次的模型和选项，放行方式用 [permissionMode]。
  SessionConfig modelOf(Runtime runtime, {PermissionMode? permissionMode}) {
    final SessionConfig(:modelId, :options) = configOf(runtime);
    return SessionConfig(modelId: modelId, options: options, permissionMode: permissionMode);
  }

  void remember(String hostId, String runtimeId, SessionConfig config) {
    _runtimes[hostId] = runtimeId;
    _configs[runtimeId] = config;
    unawaited(_vault.saveChoices({'runtimes': _runtimes, 'configs': _configs}));
  }
}
