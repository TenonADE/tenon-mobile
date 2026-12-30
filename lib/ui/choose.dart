import 'dart:math';

import 'package:intl/intl.dart' show toBeginningOfSentenceCase;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/model_config.dart';
import '../state/new_task.dart';
import 'line_icon.dart';
import 'theme.dart';

/// 选择列表里的一项。[onTap] 为 null 时不能选，[detail] 说明原因。
typedef Option = ({String title, String? detail, bool selected, bool danger, VoidCallback? onTap});

/// 从底部打开选择列表，[listenable] 变化时重新取 [options]。[header] 放在标题前面，[footer] 接在最后，用分隔线隔开。
Future<void> choose(
  BuildContext context,
  String title,
  List<Option> Function() options, {
  required Listenable listenable,
  List<Widget> Function()? header,
  List<Widget> Function(BuildContext context)? extraRows,
  Widget Function()? footer,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      child: ListenableBuilder(
        listenable: listenable,
        builder: (context, _) {
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 12),
            children: [
              ...?header?.call(),
              OptionTitle(title),
              for (final option in options()) OptionRow(option),
              ...?extraRows?.call(context),
              if (footer != null) ...[const OptionDivider(), footer()],
            ],
          );
        },
      ),
    ),
  ),
);

/// 选择列表里一组的标题。
class OptionTitle extends StatelessWidget {
  const OptionTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
    child: Text(title, style: context.sizes.meta(context.colors.textTertiary, weight: FontWeight.w600)),
  );
}

class OptionDivider extends StatelessWidget {
  const OptionDivider({super.key});

  @override
  Widget build(BuildContext context) =>
      Divider(height: 9, thickness: 1, indent: 20, endIndent: 20, color: context.colors.borderSubtle);
}

/// 选择列表里的一行，点了就收起列表。[close] 为 false 时不收起。[leading] 是彩色图标，代替 [icon]。
class OptionRow extends StatelessWidget {
  const OptionRow(this.option, {super.key, this.icon, this.leading, this.close = true});

  final Option option;
  final LineIconData? icon;
  final Widget? leading;
  final bool close;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (:title, :detail, :selected, :danger, :onTap) = option;
    return Semantics(
      selected: selected,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                if (close) Navigator.pop(context);
                onTap();
              },
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            spacing: 12,
            children: [
              ?leading,
              if (icon case final icon?)
                LineIcon(icon, size: context.sizes.iconToolbar, color: danger ? colors.error : colors.textSecondary),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      title,
                      style: context.sizes.ui(
                        onTap == null
                            ? colors.textTertiary
                            : danger
                            ? colors.error
                            : colors.textPrimary,
                      ),
                    ),
                    if (detail != null) Text(detail, style: context.sizes.meta(colors.textSecondary)),
                  ],
                ),
              ),
              if (selected) LineIcon(LineIcons.check, size: context.sizes.icon, color: colors.link),
            ],
          ),
        ),
      ),
    );
  }
}

/// Agent 的名称首字母大写。
String capitalize(String harness) => harness[0].toUpperCase() + harness.substring(1);

/// 选 Agent 时的一项，不能用的说明原因。
Option runtimeOption(Strings strings, Runtime runtime, {required bool selected, required VoidCallback onTap}) => (
  title: capitalize(runtime.harness),
  detail: switch (runtime.discoveryStatus) {
    null || RuntimeDiscoveryStatus.ready => runtime.accountId,
    RuntimeDiscoveryStatus.discovering => strings.assistantDiscovering,
    RuntimeDiscoveryStatus.notInstalled => strings.assistantNotInstalled,
    RuntimeDiscoveryStatus.notLoggedIn => strings.assistantNotLoggedIn,
    RuntimeDiscoveryStatus.failed => strings.assistantUnavailable(runtime.discoveryError!),
  },
  selected: selected,
  danger: false,
  onTap: NewTask.usable(runtime) ? onTap : null,
);

String? modelOf(Runtime runtime, String? id) =>
    runtime.models.where((model) => model.id == id).firstOrNull?.label ?? id;

/// 模型和思考深度，例如“Opus 5.6 · High”。
String modelSummary(Strings strings, Runtime runtime, SessionConfig config) {
  final model = findModel(runtime, config.modelId);
  final effort = model?.optionDescriptors.where(isEffort).firstOrNull;
  return [
    model?.label ?? config.modelId ?? strings.defaultModel,
    if (effort != null) optionValue(strings, effort, config.options?[effort.id]),
  ].join(' · ');
}

String optionLabel(Strings strings, ModelOptionDescriptor option) =>
    strings.modelOption(isEffort(option) ? 'effort' : option.id, option.label);

/// 深度的取值是同一套英文词，不翻译，和桌面端一致。
String _choiceName(SelectOptionDescriptor option, ModelOptionChoice choice) =>
    isEffort(option) ? toBeginningOfSentenceCase(choice.label) : choice.label;

/// 模型选项选了 [value] 时显示的取值，没选时是默认的。
String optionValue(Strings strings, ModelOptionDescriptor option, Object? value) => switch (option) {
  SelectOptionDescriptor(:final options, :final defaultValue) => switch (options
      .where((choice) => choice.id == (value ?? defaultValue))
      .firstOrNull) {
    null => strings.optionDefault,
    final choice => _choiceName(option, choice),
  },
  BooleanOptionDescriptor(:final defaultValue) =>
    (value ?? defaultValue) == true ? strings.optionOn : strings.optionOff,
};

/// 一个模型选项的各个取值。
List<Option> valueOptions(SelectOptionDescriptor option, Object? value, {required ValueChanged<String> onPick}) => [
  for (final choice in option.options)
    (
      title: choice.label,
      detail: null,
      selected: choice.id == (value ?? option.defaultValue),
      danger: false,
      onTap: () => onPick(choice.id),
    ),
];

/// Agent 支持的各档权限。
List<Option> modeOptions(
  Strings strings,
  List<PermissionMode> modes,
  PermissionMode? picked, {
  required void Function(PermissionMode mode) onPick,
}) => [
  for (final mode in modes)
    (
      title: modeName(strings, mode),
      detail: modeHint(strings, mode),
      selected: mode == picked,
      danger: mode == PermissionMode.fullAccess,
      onTap: () => onPick(mode),
    ),
];

/// 可以选的各档权限和图标，包括计划模式。完全访问排在最后。
List<(LineIconData, Option)> permissionOptions(
  Strings strings,
  Runtime runtime,
  SessionConfig config, {
  required ValueChanged<SessionConfig> onPick,
}) {
  final RuntimeCapabilities(:permissionModes, :planMode) = runtime.capabilities;
  final plan = config.planMode == true;
  (LineIconData, Option) row(PermissionMode mode) => (
    modeIcon(mode),
    modeOptions(
      strings,
      [mode],
      plan ? null : modeFor(runtime, config.permissionMode),
      onPick: (mode) => onPick(withMode(config, mode)),
    ).single,
  );
  bool late(PermissionMode mode) => mode == PermissionMode.auto || mode == PermissionMode.fullAccess;
  return [
    for (final mode in permissionModes)
      if (!late(mode)) row(mode),
    if (planMode)
      (
        modeIcon(null, plan: true),
        (
          title: strings.permissionMode('plan'),
          detail: strings.permissionHint('plan'),
          selected: plan,
          danger: false,
          onTap: () => onPick(withPlan(config)),
        ),
      ),
    for (final mode in permissionModes)
      if (late(mode)) row(mode),
  ];
}

LineIconData modeIcon(PermissionMode? mode, {bool plan = false}) => plan
    ? LineIcons.eye
    : switch (mode) {
        null => LineIcons.slidersHorizontal,
        PermissionMode.approvalRequired => LineIcons.shield,
        PermissionMode.autoAcceptEdits => LineIcons.pencilSimple,
        PermissionMode.auto => LineIcons.shieldCheck,
        PermissionMode.fullAccess => LineIcons.shieldWarning,
      };

String modeName(Strings strings, PermissionMode? mode) => strings.permissionMode(_modeKey(mode));

String modeHint(Strings strings, PermissionMode? mode) => strings.permissionHint(_modeKey(mode));

/// 不知道是哪一档时用文案里的 other。
String _modeKey(PermissionMode? mode) => mode?.value.replaceAll('-', '_') ?? '';

/// 左边是标签的一行，[child] 是内容。
class LabelRow extends StatelessWidget {
  const LabelRow({required this.label, required this.labels, required this.child, super.key});

  final String label;

  /// 各行的标签。标签列放得下其中最长的单词，各行的内容才能对齐。
  final List<String> labels;
  final Widget child;

  double _labelWidth(BuildContext context, TextStyle style) {
    final scaler = MediaQuery.textScalerOf(context);
    final painter = TextPainter(textDirection: Directionality.of(context), textScaler: scaler);
    var width = scaler.scale(64);
    for (final label in labels) {
      painter
        ..text = TextSpan(text: label, style: style)
        ..layout();
      width = max(width, painter.minIntrinsicWidth);
    }
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(
      context.sizes.meta(
        context.colors.textTertiary,
        // 系统开了粗体文字时 Text 会自动加粗，量宽度时要一致。
        weight: MediaQuery.boldTextOf(context) ? FontWeight.bold : null,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        spacing: 12,
        children: [
          SizedBox(
            width: _labelWidth(context, style),
            child: Text(label, style: style),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// 一项选择的当前值，点开换。
class ChoiceField extends StatelessWidget {
  const ChoiceField({
    super.key,
    required this.label,
    required this.labels,
    required this.value,
    required this.onTap,
    this.detail,
    this.danger = false,
  });

  final String label;
  final List<String> labels;
  final String value;
  final String? detail;
  final bool danger;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      child: LabelRow(
        label: label,
        labels: labels,
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.sizes.ui(danger ? colors.error : colors.textPrimary),
                  ),
                  if (detail case final detail?) Text(detail, style: context.sizes.meta(colors.textSecondary)),
                ],
              ),
            ),
            LineIcon(LineIcons.caretRight, size: 16, color: colors.textTertiary),
          ],
        ),
      ),
    );
  }
}
