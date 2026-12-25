import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../connection/dial.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import '../state/tasks.dart';
import 'action_sheet.dart';
import 'connection_notice.dart';
import 'pair_page.dart';
import 'section.dart';
import 'theme.dart';

/// 已配对的电脑、任务页的显示设置和 App 版本。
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
    final colors = context.colors;
    final view = widget.computers.view;
    final label = context.sizes.ui(colors.textPrimary);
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
                InkWell(
                  onTap: () =>
                      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PairPage(widget.computers))),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      spacing: 12,
                      children: [
                        Icon(PhosphorIcons.plus, size: 18, color: colors.link),
                        Expanded(child: Text(strings.addComputer, style: label)),
                        Icon(PhosphorIcons.caretRight, size: 16, color: colors.textTertiary),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Section(
              divided: true,
              title: strings.appearance,
              children: [
                InkWell(
                  onTap: () => showActionSheet(context, strings.recentRange, [
                    for (final range in RecentRange.values)
                      SheetItem(
                        strings.recentRangeOption(range.name),
                        checked: range == view.range,
                        onTap: () => view.range = range,
                      ),
                  ]),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      spacing: 12,
                      children: [
                        Expanded(child: Text(strings.recentRange, style: label)),
                        Text(
                          strings.recentRangeOption(view.range.name),
                          style: context.sizes.meta(colors.textTertiary),
                        ),
                        Icon(PhosphorIcons.caretRight, size: 16, color: colors.textTertiary),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Section(
              divided: true,
              title: strings.about,
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Expanded(child: Text(strings.appVersion, style: label)),
                      FutureBuilder(
                        future: _package,
                        builder: (_, snapshot) => Text(switch (snapshot.data) {
                          null => '',
                          final package => '${package.version} (${package.buildNumber})',
                        }, style: context.sizes.meta(colors.textTertiary)),
                      ),
                    ],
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
      padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(PhosphorIcons.laptop, size: 18, color: colors.textSecondary),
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
            icon: Icon(PhosphorIcons.trash, size: 20, color: colors.textTertiary),
          ),
        ],
      ),
    );
  }
}
