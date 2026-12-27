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
