import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import 'section.dart';

String? pluginText(Object? value, Strings s) => switch (value) {
  String text => text,
  Map names => (names[s.localeName] ?? names['en'] ?? names['zh']) as String?,
  _ => null,
};

bool bindable(PluginInfo p) => p.manifest.activation == null && p.manifest.contributes.coordinator != true;

class PluginToggle extends StatelessWidget {
  const PluginToggle(this.id, this.plugin, {super.key, required this.checked, this.description, this.onChanged});
  final String id;
  final PluginInfo? plugin;
  final bool checked;
  final String? description;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final manifest = plugin?.manifest;
    return SettingRow(
      pluginText(manifest?.name, s) ?? id,
      description: description ?? pluginText(manifest?.description, s) ?? (id == 'memory' ? s.domoMemory : null),
      trailing: Switch(value: checked, onChanged: onChanged),
      onTap: onChanged == null ? null : () => onChanged!(!checked),
    );
  }
}
