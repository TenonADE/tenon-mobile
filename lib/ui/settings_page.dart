import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../connection/dial.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import 'appearance_page.dart';
import 'connection_notice.dart';
import 'pair_page.dart';
import 'place_icon.dart';
import 'section.dart';
import 'theme.dart';

/// 已配对的电脑、外观和 App 版本。
class SettingsPage extends StatefulWidget {
  const SettingsPage(this.computers, {super.key});

  final Computers computers;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _package = PackageInfo.fromPlatform();

  Future<void> _remove(Computer computer) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final strings = Strings.of(context);
        final colors = context.colors;
        return AlertDialog(
          title: Text(strings.removeTitle(computer.host.name)),
          content: Text(strings.removeBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(foregroundColor: colors.error),
              child: Text(strings.remove),
            ),
          ],
        );
      },
    );
    if (confirmed ?? false) await widget.computers.remove(computer);
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 24),
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 10), child: PageTitle(strings.settings)),
            Section(
              divided: true,
              title: strings.computers,
              children: [
                for (final computer in widget.computers.all) _ComputerRow(computer, onRemove: () => _remove(computer)),
                SettingRow(
                  strings.addComputer,
                  icon: PhosphorIcons.plus,
                  onTap: () =>
                      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PairPage(widget.computers))),
                ),
              ],
            ),
            Section(
              children: [
                SettingRow(
                  strings.appearance,
                  icon: PhosphorIcons.palette,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => AppearancePage(widget.computers.appearance, widget.computers.view),
                    ),
                  ),
                ),
              ],
            ),
            Section(
              title: strings.about,
              children: [
                FutureBuilder(
                  future: _package,
                  builder: (_, snapshot) => SettingRow(
                    strings.appVersion,
                    value: switch (snapshot.data) {
                      null => null,
                      final package => '${package.version} (${package.buildNumber})',
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ComputerRow extends StatelessWidget {
  const _ComputerRow(this.computer, {required this.onRemove});

  final Computer computer;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Computer(:host, :status, :error) = computer;
    final state = switch (status) {
      ConnectionStatus.open => switch (computer.client.transport) {
        Transport.webrtc => strings.stateWebRtc,
        Transport.relay => strings.stateRelay,
        _ => strings.stateDirect,
      },
      ConnectionStatus.connecting => strings.stateConnecting,
      ConnectionStatus.reconnecting => strings.stateReconnecting,
      ConnectionStatus.untrusted => strings.stateUntrusted,
      ConnectionStatus.incompatible => strings.stateIncompatible,
    };
    final reason = switch (status) {
      ConnectionStatus.open when error != null => strings.loadFailed(host.name, error),
      ConnectionStatus.open when !computer.reportsActivity => strings.activityUpgrade(host.name),
      ConnectionStatus.open => null,
      ConnectionStatus.connecting || ConnectionStatus.reconnecting => switch (computer.client.failure) {
        DialFailure.unreachable => strings.pairUnreachable,
        DialFailure.handshake => strings.reasonWrongComputer,
        final failure => relayProblem(strings, failure),
      },
      ConnectionStatus.untrusted => strings.reasonUntrusted,
      ConnectionStatus.incompatible => strings.pairIncompatible,
    };
    final detail = context.sizes.meta(colors.textTertiary);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: PlaceIcon(computer.icon, fallback: PhosphorIcons.monitor, size: context.sizes.iconToolbar),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(host.name, style: context.sizes.ui(colors.textPrimary)),
                Row(
                  spacing: 6,
                  children: [
                    Dot(connectionColor(colors, status)),
                    Expanded(child: Text(state, style: detail)),
                  ],
                ),
                if (reason != null) Text(reason, style: detail.copyWith(color: colors.textSecondary)),
                if (host.addresses.isNotEmpty) Text(host.addresses.join('\n'), style: detail),
                if (host.relay case HostRelay(:final url)) Text(strings.relayAddress(url), style: detail),
              ],
            ),
          ),
          IconButton(
            onPressed: onRemove,
            tooltip: strings.removeComputer(host.name),
            icon: Icon(PhosphorIcons.trash, size: context.sizes.icon, color: colors.textTertiary),
          ),
        ],
      ),
    );
  }
}
