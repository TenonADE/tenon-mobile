import 'package:material_ui/material_ui.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import 'theme.dart';

Color connectionColor(TenonColors colors, ConnectionStatus status) => switch (status) {
  ConnectionStatus.open => colors.success,
  ConnectionStatus.connecting || ConnectionStatus.reconnecting => colors.waitingDot,
  ConnectionStatus.untrusted || ConnectionStatus.incompatible => colors.error,
};

class Dot extends StatelessWidget {
  const Dot(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) => Center(
    widthFactor: 1,
    child: Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    ),
  );
}

/// 一台电脑的连接状态，出问题时说明怎么办。
class ConnectionNotice extends StatelessWidget {
  const ConnectionNotice(this.computer, {super.key});

  final Computer computer;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Computer(:status, :error) = computer;
    final name = computer.host.name;
    final open = status == ConnectionStatus.open;
    final text = switch (status) {
      ConnectionStatus.open => error == null ? strings.connected(name) : strings.loadFailed(name, error),
      ConnectionStatus.connecting => strings.connecting(name),
      ConnectionStatus.reconnecting => strings.reconnecting(name),
      ConnectionStatus.untrusted => strings.untrusted(name),
      ConnectionStatus.incompatible => strings.incompatible(name),
    };
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: open && error == null
          ? const EdgeInsets.symmetric(horizontal: 4)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: open && error == null
          ? null
          : BoxDecoration(
              color: open || status == ConnectionStatus.untrusted || status == ConnectionStatus.incompatible
                  ? colors.errorSurface
                  : colors.waitingSurface,
              borderRadius: TenonRadius.xl,
            ),
      child: Row(
        spacing: 8,
        children: [
          Dot(connectionColor(colors, status)),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13, color: colors.textSecondary)),
          ),
        ],
      ),
    );
  }
}
