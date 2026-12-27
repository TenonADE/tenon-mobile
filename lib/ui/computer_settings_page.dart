import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import 'away_page.dart';
import 'choose.dart';
import 'connection_notice.dart';
import 'harness_mark.dart';
import 'partner_page.dart';
import 'place_icon.dart';
import 'quota_bar.dart';
import 'runtime_detail_page.dart';
import 'runtime_info.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 单台电脑设置页（第 2 级）：连接诊断信息、搭档、Agent 列表（含刷新）与移除电脑。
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

  void _openPartner([Partner? partner]) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PartnerPage(widget.computer, partner: partner)));

  Future<void> _remove() async {
    final computer = widget.computer;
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
      body: SafeArea(
        bottom: false,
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
                  child: ListView(
                    padding: EdgeInsets.only(
                      top: SpaceTokens.space4,
                      bottom: MediaQuery.paddingOf(context).bottom + SpaceTokens.space24,
                    ),
                    children: [
                      Section(
                        title: strings.connectionInfo,
                        divided: true,
                        children: [
                          _ConnectionCard(computer),
                          SettingRow(
                            strings.awayTitle,
                            icon: PhosphorIcons.globe,
                            onTap: () =>
                                Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AwayPage(computer))),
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
                              _PartnerRow(
                                partner,
                                runtime: computer.runtimeById(partner.runtimeId),
                                onTap: () => _openPartner(partner),
                              ),
                            SettingRow(strings.partnerNew, icon: PhosphorIcons.plus, onTap: _openPartner),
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
                                      Icon(PhosphorIcons.arrowsClockwise, size: context.sizes.icon),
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
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute<void>(
                                    builder: (_) => RuntimeDetailPage(computer, runtime.id, initialRuntime: runtime),
                                  ),
                                ),
                              ),
                        ],
                      ),
                      Section(children: [RemoveRow(strings.removeThisComputer, onTap: _remove)]),
                    ],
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
            child: PlaceIcon(computer.icon, fallback: PhosphorIcons.monitor, size: context.sizes.iconToolbar),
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

/// 一个搭档：Agent 的图标、名字、适合做什么和模型。
class _PartnerRow extends StatelessWidget {
  const _PartnerRow(this.partner, {required this.runtime, required this.onTap});

  final Partner partner;

  /// Agent 已经不在这台电脑上时为 null。
  final Runtime? runtime;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Partner(:name, :description, config: SessionConfig(:modelId)) = partner;
    final model = switch (runtime) {
      null => modelId,
      final runtime => modelOf(runtime, modelId) ?? defaultModel(strings, runtime),
    };
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: max(44, context.sizes.rowTall)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
          child: Row(
            spacing: SpaceTokens.space12,
            children: [
              HarnessMark(runtime?.harness, size: context.sizes.iconToolbar),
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
                      style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                    ),
                    if (description != null)
                      Text(
                        description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.sizes.meta(colors.textSecondary),
                      ),
                    if (model != null)
                      Text(
                        model,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.sizes.meta(colors.textTertiary),
                      ),
                  ],
                ),
              ),
              Icon(PhosphorIcons.caretRight, size: context.sizes.icon, color: colors.textTertiary),
            ],
          ),
        ),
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
              Icon(PhosphorIcons.caretRight, size: context.sizes.icon, color: colors.textTertiary),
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
