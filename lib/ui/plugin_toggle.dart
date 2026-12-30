import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/computer.dart';
import 'section.dart';

String? pluginText(Object? value, Strings s) => switch (value) {
  String text => text,
  Map names => (names[s.localeName] ?? names['en'] ?? names['zh']) as String?,
  _ => null,
};

class BuiltinPlugins extends StatefulWidget {
  const BuiltinPlugins(this.computer, {super.key});
  final Computer computer;

  @override
  State<BuiltinPlugins> createState() => _BuiltinPluginsState();
}

class _BuiltinPluginsState extends State<BuiltinPlugins> {
  final _saving = <String>{};

  Future<void> _toggle(PluginInfo plugin, bool enabled) async {
    final id = plugin.manifest.id;
    if (_saving.contains(id)) return;
    setState(() => _saving.add(id));
    try {
      await widget.computer.setBuiltinEnabled(plugin, enabled);
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(Strings.of(context).changeFailed('$error'))));
      }
    } finally {
      if (mounted) setState(() => _saving.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final plugins = widget.computer.builtinPlugins;
    final error = widget.computer.pluginError;
    if (plugins.isEmpty && error == null) return const SizedBox.shrink();
    return Section(
      title: s.builtinFeatures,
      divided: true,
      children: [
        if (error != null) SettingRow(s.plugin, description: s.injectedFailed(error)),
        for (final p in plugins) _row(s, p),
      ],
    );
  }

  Widget _row(Strings s, PluginInfo p) {
    final manifest = p.manifest;
    final id = manifest.id;
    final saving = _saving.contains(id);
    return MergeSemantics(
      child: SettingRow(
        pluginText(manifest.name, s) ?? id,
        description: p.status == PluginInfoStatus.failed
            ? s.domoFailedStatus
            : pluginText(manifest.description, s) ?? (id == 'memory' ? s.domoMemory : null),
        trailing: Switch(value: p.enabled, onChanged: saving ? null : (on) => _toggle(p, on)),
        onTap: saving ? null : () => _toggle(p, !p.enabled),
      ),
    );
  }
}
