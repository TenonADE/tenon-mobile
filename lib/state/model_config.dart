import 'package:tenon_protocol/tenon_protocol.dart';

/// 模型、思考深度和其他选项怎么定，规则和桌面端的 `session-config.ts` 一致。

/// 模型选项是思考深度。各 Agent 给它起的编号不同。
bool isEffort(ModelOptionDescriptor option) =>
    const {'effort', 'thinking', 'reasoning_effort', 'thought_level'}.contains(option.id);

RuntimeModel? findModel(Runtime? runtime, String? id) => runtime?.models.where((model) => model.id == id).firstOrNull;

/// 可以选的模型。Claude 的清单里另有一条叫 default 的别名，知道默认是哪个模型时不列它，已经选了它的仍列出。
List<RuntimeModel> listedModels(Runtime runtime, [String? picked]) => [
  for (final model in runtime.models)
    if (model.id != 'default' || runtime.defaultModelId == null || picked == model.id) model,
];

Object? defaultOf(ModelOptionDescriptor option) => switch (option) {
  SelectOptionDescriptor(:final defaultValue) => defaultValue,
  BooleanOptionDescriptor(:final defaultValue) => defaultValue,
};

/// 换模型。新模型也有的选项和取值保留，其余丢掉。思考深度始终写明是哪一档。
SessionConfig withModel(Runtime runtime, SessionConfig config, String modelId) {
  final options = <String, Object?>{};
  for (final option in findModel(runtime, modelId)?.optionDescriptors ?? const <ModelOptionDescriptor>[]) {
    final value = config.options?[option.id];
    final kept = switch (option) {
      SelectOptionDescriptor(:final options) => options.any((choice) => choice.id == value),
      BooleanOptionDescriptor() => value is bool,
    };
    if (kept) {
      options[option.id] = value;
    } else if (option is SelectOptionDescriptor && isEffort(option)) {
      options[option.id] = _startEffort(runtime, option);
    }
  }
  return SessionConfig(
    modelId: modelId,
    options: options.isEmpty ? null : options,
    permissionMode: config.permissionMode,
    planMode: config.planMode,
  );
}

/// 没选过深度时用哪一档。有的 Agent 只说明默认模型的，其他模型也支持就跟着用。
String _startEffort(Runtime runtime, SelectOptionDescriptor effort) {
  final common = findModel(
    runtime,
    runtime.defaultModelId,
  )?.optionDescriptors.where((option) => option.id == effort.id).firstOrNull;
  final ids = [for (final choice in effort.options) choice.id];
  return [
    effort.defaultValue,
    if (common != null) defaultOf(common),
    'medium',
  ].whereType<String>().firstWhere(ids.contains, orElse: () => ids.first);
}

/// 改一个模型选项。
SessionConfig withOption(SessionConfig config, String id, Object value) => SessionConfig(
  modelId: config.modelId,
  options: {...?config.options, id: value},
  permissionMode: config.permissionMode,
  planMode: config.planMode,
);

/// 实际会用的一档：选过又支持就用 [mode]，否则优先自动，其次编辑前询问，再没有就用唯一的一档。
/// 和协议的 defaultPermission 一致，电脑也按它补。没有档位的 Agent 为 null。
PermissionMode? modeFor(Runtime runtime, PermissionMode? mode) {
  final modes = runtime.capabilities.permissionModes;
  return [mode, PermissionMode.auto, PermissionMode.approvalRequired].where(modes.contains).firstOrNull ??
      modes.firstOrNull;
}

/// 沿用 [mode]，不支持时留空，由电脑按模型定下具体一档。
PermissionMode? carryMode(Runtime runtime, PermissionMode? mode) =>
    runtime.capabilities.permissionModes.contains(mode) ? mode : null;

/// 换权限，退出计划模式。
SessionConfig withMode(SessionConfig config, PermissionMode mode) =>
    SessionConfig(modelId: config.modelId, options: config.options, permissionMode: mode);

/// 进计划模式。原来的权限留着，同意方案后电脑会恢复它。
SessionConfig withPlan(SessionConfig config) => SessionConfig(
  modelId: config.modelId,
  options: config.options,
  permissionMode: config.permissionMode,
  planMode: true,
);

/// 补全实际会用的模型和深度。不知道会用哪个模型时不猜。
SessionConfig completeConfig(Runtime runtime, SessionConfig config) =>
    switch (findModel(runtime, config.modelId ?? runtime.defaultModelId)) {
      null => config,
      final model => withModel(runtime, config, model.id),
    };

/// 新对话开始时的配置：沿用 [saved]。模型已经没有时用 Agent 的默认模型，Agent 没说明就用第一个。权限没选过或不支持时留空。
SessionConfig startConfig(Runtime runtime, [SessionConfig saved = const SessionConfig()]) {
  final config = SessionConfig(
    modelId: saved.modelId,
    options: saved.options,
    permissionMode: carryMode(runtime, saved.permissionMode),
    planMode: runtime.capabilities.planMode && saved.planMode == true ? true : null,
  );
  final model =
      findModel(runtime, saved.modelId) ??
      findModel(runtime, runtime.defaultModelId) ??
      listedModels(runtime).firstOrNull;
  return model == null ? config : withModel(runtime, config, model.id);
}
