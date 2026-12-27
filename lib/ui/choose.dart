import 'dart:math';

import 'package:intl/intl.dart' show toBeginningOfSentenceCase;
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/new_task.dart';
import 'theme.dart';

/// 选择列表里的一项。[onTap] 为 null 时不能选，[detail] 说明原因。
typedef Option = ({String title, String? detail, bool selected, bool danger, VoidCallback? onTap});

/// 从底部打开选择列表，[listenable] 变化时重新取 [options]。
Future<void> choose(
  BuildContext context,
  String title,
  List<Option> Function() options, {
  required Listenable listenable,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      child: ListenableBuilder(
        listenable: listenable,
        builder: (context, _) {
          final all = options();
          return ListView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 12),
            itemCount: all.length + 1,
            itemBuilder: (_, index) => index == 0
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: Text(title, style: context.sizes.meta(context.colors.textTertiary, weight: FontWeight.w600)),
                  )
                : _OptionRow(all[index - 1]),
          );
        },
      ),
    ),
  ),
);

class _OptionRow extends StatelessWidget {
  const _OptionRow(this.option);

  final Option option;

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
                Navigator.pop(context);
                onTap();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            spacing: 12,
            children: [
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
              if (selected) Icon(PhosphorIcons.check, size: context.sizes.icon, color: colors.link),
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

String defaultModel(Strings strings, Runtime runtime) => switch (modelOf(runtime, runtime.defaultModelId)) {
  null => strings.defaultModel,
  final name => strings.defaultModelNamed(name),
};

/// Agent 的各个模型。
List<Option> modelOptions(Runtime runtime, String? picked, {required void Function(String id) onPick}) => [
  for (final RuntimeModel(:id, :label) in runtime.models)
    (title: label, detail: id == label ? null : id, selected: id == picked, danger: false, onTap: () => onPick(id)),
];

/// 模型选项是思考深度。各 Agent 给它起的编号不同。
bool isEffort(ModelOptionDescriptor option) => const {'effort', 'thinking', 'reasoning_effort'}.contains(option.id);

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

/// 一个模型选项的各个取值。Agent 没说默认是哪个时，多一项“默认”，[required] 时没有这一项。
List<Option> valueOptions(
  Strings strings,
  ModelOptionDescriptor option,
  Object? value, {
  required void Function(Object? value) onPick,
  bool required = false,
}) {
  Option row(String title, Object? next, {required bool selected}) =>
      (title: title, detail: null, selected: selected, danger: false, onTap: () => onPick(next));
  return switch (option) {
    SelectOptionDescriptor(:final options, :final defaultValue) => [
      if (defaultValue == null && !required) row(strings.optionDefault, null, selected: value == null),
      for (final choice in options)
        row(_choiceName(option, choice), choice.id, selected: choice.id == (value ?? defaultValue)),
    ],
    BooleanOptionDescriptor(:final defaultValue) => [
      for (final on in [true, false])
        row(on ? strings.optionOn : strings.optionOff, on, selected: on == (value ?? defaultValue ?? false)),
    ],
  };
}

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
            Icon(PhosphorIcons.caretRight, size: 14, color: colors.textTertiary),
          ],
        ),
      ),
    );
  }
}
