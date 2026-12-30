import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import 'app_shell.dart';
import 'away_page.dart';
import 'computer_options.dart';
import 'confirm.dart';
import 'connection_notice.dart';
import 'harness_mark.dart';
import 'line_icon.dart';
import 'partner_page.dart';
import 'partner_row.dart';
import 'place_icon.dart';
import 'plugin_toggle.dart';
import 'project_sheet.dart';
import 'quota_bar.dart';
import 'runtime_detail_page.dart';
import 'runtime_info.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 单台电脑设置页（第 2 级）：连接信息、搭档、Agent 和这台电脑上的设置。
class ComputerSettingsPage extends StatefulWidget {
  const ComputerSettingsPage(this.computers, this.computer, {super.key});

  final Computers computers;
  final Computer computer;

  @override
  State<ComputerSettingsPage> createState() => _ComputerSettingsPageState();
}

class _ComputerSettingsPageState extends State<ComputerSettingsPage> {
  bool _refreshing = false;

  Future<void> _refreshAll() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    final strings = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.computer.refreshAllRuntimes();
    } on Exception catch (error) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(strings.refreshFailed('$error'))));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  /// 占整个窗口，填到一半时不会被左栏换掉。
  void _openPartner([Partner? partner]) => Navigator.of(
    context,
    rootNavigator: true,
  ).push(MaterialPageRoute<void>(builder: (_) => PartnerPage(widget.computers, widget.computer, partner: partner)));

  Future<void> _remove() async {
    final computer = widget.computer;
    final strings = Strings.of(context);
    final confirmed = await showConfirm(
      context,
      title: strings.removeTitle(computer.host.name),
      body: strings.removeBody,
      action: strings.remove,
      danger: true,
    );
    if (confirmed ?? false) {
      await widget.computers.remove(computer);
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return Scaffold(
      body: PageArea(
        child: ListenableBuilder(
          // 监听 Computers 而非单个 Computer，移除时避免触碰已释放的 ChangeNotifier。
          listenable: widget.computers,
          builder: (context, _) {
            final computer = widget.computer;
            final online = computer.status == ConnectionStatus.open;
            final runtimes = sortRuntimes(computer.runtimes);
            return Column(
              children: [
                PageBar(computer.host.name),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.only(
                      top: SpaceTokens.space4,
                      bottom: MediaQuery.paddingOf(context).bottom + SpaceTokens.space24,
                    ),
                    child: Column(
                      children: [
                        Section(
                          title: strings.connectionInfo,
                          divided: true,
                          children: [
                            _ConnectionCard(computer),
                            if (online && computer.client.supports((f) => f.displaySettings))
                              SettingRow(
                                strings.computerEdit,
                                icon: LineIcons.pencilSimple,
                                onTap: () => showComputerSheet(context, computer),
                              ),
                            SettingRow(
                              strings.awayTitle,
                              icon: LineIcons.globe,
                              onTap: () => AppShell.open(context, AwayPage(computer)),
                            ),
                          ],
                        ),
                        // 电脑的版本太旧时没有搭档。
                        if (computer.partners case final partners? when online)
                          Section(
                            title: strings.partners,
                            divided: true,
                            children: [
                              if (partners.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.all(SpaceTokens.space16),
                                  child: Text(strings.partnersEmpty, style: context.sizes.meta(colors.textSecondary)),
                                ),
                              for (final partner in partners)
                                PartnerRow(
                                  partner,
                                  runtime: computer.runtimeById(partner.runtimeId),
                                  onTap: () => _openPartner(partner),
                                  trailing: LineIcon(
                                    LineIcons.caretRight,
                                    size: context.sizes.icon,
                                    color: colors.textTertiary,
                                  ),
                                ),
                              SettingRow(strings.partnerNew, icon: LineIcons.plus, onTap: _openPartner),
                            ],
                          ),
                        Section(
                          title: strings.assistants,
                          divided: true,
                          trailing: online
                              ? TextButton(
                                  onPressed: _refreshing ? null : _refreshAll,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: SpaceTokens.space8,
                                    children: [
                                      if (_refreshing)
                                        SizedBox.square(
                                          dimension: context.sizes.icon,
                                          child: const CircularProgressIndicator(strokeWidth: 2),
                                        )
                                      else
                                        LineIcon(LineIcons.arrowsClockwise, size: context.sizes.icon),
                                      Text(strings.refresh),
                                    ],
                                  ),
                                )
                              : null,
                          children: [
                            if (!online)
                              Padding(
                                padding: const EdgeInsets.all(SpaceTokens.space16),
                                child: Text(strings.assistantsOffline, style: context.sizes.meta(colors.textSecondary)),
                              )
                            else if (runtimes.isEmpty)
                              Padding(
                                padding: const EdgeInsets.all(SpaceTokens.space16),
                                child: Text(strings.noAssistants, style: context.sizes.meta(colors.textSecondary)),
                              )
                            else
                              for (final runtime in runtimes)
                                _RuntimeRow(
                                  runtime,
                                  allRuntimes: runtimes,
                                  onTap: () => AppShell.open(
                                    context,
                                    RuntimeDetailPage(computer, runtime.id, initialRuntime: runtime),
                                  ),
                                ),
                          ],
                        ),
                        if (online && !computer.client.ordinary && computer.client.supports((f) => f.builtinPlugins))
                          BuiltinPlugins(computer),
                        ComputerOptions(computer),
                        Section(children: [RemoveRow(strings.removeThisComputer, onTap: _remove)]),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard(this.computer);

  final Computer computer;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Computer(:host, :status) = computer;
    final state = computerConnectionState(strings, computer);
    final reason = computerConnectionReason(strings, computer);
    final detail = context.sizes.meta(colors.textTertiary);
    return Padding(
      padding: const EdgeInsets.all(SpaceTokens.space16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: SpaceTokens.space12,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: SpaceTokens.space4 / 2),
            child: PlaceIcon.computer(computer, size: context.sizes.iconToolbar),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: SpaceTokens.space4,
              children: [
                Row(
                  spacing: SpaceTokens.space8,
                  children: [
                    Dot(connectionColor(colors, status)),
                    Expanded(child: Text(state, style: context.sizes.ui(colors.textPrimary))),
                  ],
                ),
                if (status != ConnectionStatus.open)
                  Text(strings.computerEditOffline, style: context.sizes.meta(colors.textSecondary)),
                if (reason != null) Text(reason, style: detail.copyWith(color: colors.textSecondary)),
                if (host.addresses.isNotEmpty) Text(host.addresses.join('\n'), style: detail),
                if (host.relay case HostRelay(:final url)) Text(strings.relayAddress(url), style: detail),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RuntimeRow extends StatelessWidget {
  const _RuntimeRow(this.runtime, {required this.allRuntimes, required this.onTap});

  final Runtime runtime;
  final List<Runtime> allRuntimes;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final status = discoveryOf(runtime);
    final notInstalled = status == RuntimeDiscoveryStatus.notInstalled;
    final name = runtimeDisplayName(runtime, allRuntimes);
    final subtitle = switch (status) {
      RuntimeDiscoveryStatus.ready => () {
        final parts = [
          if (runtime.cliVersion case final version? when version.isNotEmpty) 'v$version',
          if (runtime.models.isNotEmpty) strings.runtimeModelsCount(runtime.models.length),
        ];
        return parts.isEmpty ? strings.discoveryReady : parts.join(' · ');
      }(),
      RuntimeDiscoveryStatus.discovering => strings.discoveryDiscovering,
      RuntimeDiscoveryStatus.notLoggedIn => strings.discoveryNotLoggedIn,
      RuntimeDiscoveryStatus.failed =>
        (runtime.discoveryError?.isNotEmpty ?? false) ? runtime.discoveryError! : strings.discoveryFailed,
      RuntimeDiscoveryStatus.notInstalled => strings.discoveryNotInstalled,
    };

    final trailing = _trailing(context, status);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: max(44, context.sizes.rowTall)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
          child: Row(
            spacing: SpaceTokens.space12,
            children: [
              HarnessMark(runtime.harness, size: context.sizes.iconToolbar, dim: notInstalled),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: SpaceTokens.space4,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.sizes.ui(
                        notInstalled ? colors.textTertiary : colors.textPrimary,
                        weight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.sizes.meta(
                        status == RuntimeDiscoveryStatus.failed ? colors.error : colors.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              ?trailing,
              LineIcon(LineIcons.caretRight, size: context.sizes.icon, color: colors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }

  Widget? _trailing(BuildContext context, RuntimeDiscoveryStatus status) {
    final strings = Strings.of(context);
    final colors = context.colors;
    return switch (status) {
      RuntimeDiscoveryStatus.ready => () {
        final urgent = mostUrgentQuotaWindow(runtime.quota?.windows ?? const []);
        if (urgent != null) {
          if (urgent.usedRatio case final ratio?) {
            final color = quotaColor(colors, ratio);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: SpaceTokens.space4,
              children: [
                Text('${(ratio * 100).round()}%', style: context.sizes.meta(color, weight: FontWeight.w600)),
                QuotaBar(ratio: ratio, width: 56),
              ],
            );
          }
          if (urgent.remaining case final remaining?) {
            return Text(
              strings.quotaRemaining(formatQuotaAmount(remaining, urgent.unit)),
              style: context.sizes.meta(colors.textSecondary),
            );
          }
          return Text(strings.runtimeNoData, style: context.sizes.meta(colors.textTertiary));
        }
        if (supportsRuntimeQuota(runtime)) {
          return Text(strings.runtimeNoData, style: context.sizes.meta(colors.textTertiary));
        }
        return null;
      }(),
      RuntimeDiscoveryStatus.discovering => SizedBox.square(
        dimension: context.sizes.icon,
        child: const CircularProgressIndicator(strokeWidth: 2),
      ),
      RuntimeDiscoveryStatus.notLoggedIn => Dot(colors.waitingDot),
      RuntimeDiscoveryStatus.failed => Dot(colors.error),
      RuntimeDiscoveryStatus.notInstalled => null,
    };
  }
}
