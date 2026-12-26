import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/computers.dart';
import 'appearance_page.dart';
import 'computer_settings_page.dart';
import 'connection_notice.dart';
import 'pair_page.dart';
import 'place_icon.dart';
import 'section.dart';
import 'theme.dart';
import 'tokens.gen.dart';
import 'usage_page.dart';

/// 设置首页（第 1 级）：分为“此设备”与“电脑”两块，点进单台电脑查看连接信息与助手。
class SettingsPage extends StatefulWidget {
  const SettingsPage(this.computers, {super.key});

  final Computers computers;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _package = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: widget.computers,
          builder: (context, _) => ListView(
            padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + SpaceTokens.space24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  SpaceTokens.space16,
                  SpaceTokens.space12,
                  SpaceTokens.space16,
                  SpaceTokens.space12,
                ),
                child: PageTitle(strings.settings),
              ),
              Section(
                divided: true,
                title: strings.thisDevice,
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
                  SettingRow(
                    strings.usageStatistics,
                    icon: PhosphorIcons.chartBar,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(builder: (_) => UsagePage(widget.computers)),
                    ),
                  ),
                  FutureBuilder(
                    future: _package,
                    builder: (_, snapshot) => SettingRow(
                      strings.appVersion,
                      icon: PhosphorIcons.info,
                      value: switch (snapshot.data) {
                        null => null,
                        final package => '${package.version} (${package.buildNumber})',
                      },
                    ),
                  ),
                ],
              ),
              Section(
                divided: true,
                title: strings.computers,
                children: [
                  for (final computer in widget.computers.all)
                    _ComputerSummaryRow(
                      computer,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(builder: (_) => ComputerSettingsPage(widget.computers, computer)),
                      ),
                    ),
                  SettingRow(
                    strings.addComputer,
                    icon: PhosphorIcons.plus,
                    onTap: () =>
                        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PairPage(widget.computers))),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 首页“电脑”分组里的一行：图标、名称、状态圆点与连接简述，点击进入单台电脑页。
class _ComputerSummaryRow extends StatelessWidget {
  const _ComputerSummaryRow(this.computer, {required this.onTap});

  final Computer computer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final status = computer.status;
    final state = computerConnectionState(strings, computer);
    final warning = status == ConnectionStatus.open ? computerConnectionReason(strings, computer) : null;
    final detail = context.sizes.meta(colors.textTertiary);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: max(44, context.sizes.rowTall)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space16, vertical: SpaceTokens.space8),
          child: Row(
            spacing: SpaceTokens.space12,
            children: [
              PlaceIcon(computer.icon, fallback: PhosphorIcons.monitor, size: context.sizes.iconToolbar),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: SpaceTokens.space4,
                  children: [
                    Text(
                      computer.host.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.sizes.ui(colors.textPrimary, weight: FontWeight.w600),
                    ),
                    Row(
                      spacing: SpaceTokens.space8,
                      children: [
                        Dot(connectionColor(colors, status)),
                        Expanded(
                          child: Text(state, maxLines: 1, overflow: TextOverflow.ellipsis, style: detail),
                        ),
                      ],
                    ),
                    if (warning != null)
                      Text(
                        warning,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: detail.copyWith(color: colors.textSecondary),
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
