import 'package:tenon_protocol/tenon_protocol.dart' show RelayTier;
import 'package:material_ui/material_ui.dart';

import '../connection/daemon_client.dart';
import '../connection/dial.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import 'theme.dart';

Color connectionColor(TenonColors colors, ConnectionStatus status) => switch (status) {
  ConnectionStatus.open => colors.success,
  ConnectionStatus.connecting || ConnectionStatus.reconnecting => colors.waitingDot,
  ConnectionStatus.untrusted || ConnectionStatus.incompatible => colors.error,
};

/// 有 relay 时连不上的原因，其他原因为 null。
String? relayProblem(Strings strings, DialFailure? failure) => switch (failure) {
  DialFailure.relayUnreachable => strings.relayUnreachable,
  DialFailure.relayLimited => strings.relayLimited,
  DialFailure.relayUnsupported => strings.relayUnsupported,
  DialFailure.offline => strings.computerOffline,
  DialFailure.unreachable || DialFailure.handshake || null => null,
};

/// 电脑当前的连接态文案（直连/WebRTC/Relay/连接中/重连中/不再信任/版本不兼容）。
String computerConnectionState(Strings strings, Computer computer) => switch (computer.status) {
  ConnectionStatus.open => switch (computer.client.transport) {
    Transport.direct when computer.viaTailscale => strings.awayViaTs,
    Transport.assist => strings.awayViaAssist,
    Transport.webrtc => strings.stateWebRtc,
    Transport.relay when computer.client.ordinary => strings.stateOrdinary,
    Transport.relay when computer.client.relayTier == RelayTier.full => strings.stateFull,
    Transport.relay => strings.stateRelay,
    _ => strings.stateDirect,
  },
  ConnectionStatus.connecting => strings.stateConnecting,
  ConnectionStatus.reconnecting => strings.stateReconnecting,
  ConnectionStatus.untrusted => strings.stateUntrusted,
  ConnectionStatus.incompatible => strings.stateIncompatible,
};

/// 电脑连接或读取异常的详细原因，正常时为 null。
String? computerConnectionReason(Strings strings, Computer computer) {
  final Computer(:host, :status, :error) = computer;
  return switch (status) {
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
}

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

/// 一台电脑出了什么问题，说明怎么办。只在没连上、读取失败或版本太旧时显示。
class ConnectionNotice extends StatelessWidget {
  const ConnectionNotice(this.computer, {super.key, this.list = false});

  final Computer computer;

  /// 用在对话列表上面，断线时写明列表是上次同步的。
  final bool list;

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final Computer(:status, :error) = computer;
    final name = computer.host.name;
    final problem = relayProblem(strings, computer.client.failure);
    final text = switch (status) {
      ConnectionStatus.open when error != null => strings.loadFailed(name, error),
      ConnectionStatus.open => strings.activityUpgrade(name),
      ConnectionStatus.connecting => [strings.connecting(name), ?problem].join('\n'),
      ConnectionStatus.reconnecting => [strings.reconnecting(name), ?problem].join('\n'),
      ConnectionStatus.untrusted => strings.untrusted(name),
      ConnectionStatus.incompatible => strings.incompatible(name),
    };
    final stale = list && !computer.live && computer.sessions != null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: switch (status) {
          ConnectionStatus.open when error == null => colors.waitingSurface,
          ConnectionStatus.connecting || ConnectionStatus.reconnecting => colors.waitingSurface,
          _ => colors.errorSurface,
        },
        borderRadius: TenonRadius.md,
      ),
      child: Row(
        spacing: 8,
        children: [
          Dot(connectionColor(colors, status)),
          Expanded(
            child: Text(
              [text, if (stale) strings.listStale].join('\n'),
              style: context.sizes.meta(colors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
