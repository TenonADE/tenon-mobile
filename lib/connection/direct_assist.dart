import 'dart:async';

import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'dial.dart';
import 'socket.dart';
import 'webrtc.dart';

const _official = 'wss://relay.tenon.fans';

/// 只用配对的电脑给本机的路由，不从邀请或推送中读取官方服务器地址。
Future<Link> dialAssisted(
  ClientHandshake Function() reconnect,
  HostAssist route,
  Future<void> cancelled, {
  bool waitForDirect = false,
}) async {
  // 同网或自建中继很快可用时，不连接官方服务器。
  if (waitForDirect && await cancelled.then((_) => true).timeout(const Duration(seconds: 1), onTimeout: () => false)) {
    throw DialFailure.unreachable;
  }
  return dialWebRtc(
    reconnect,
    stunUrl: _official,
    stunAddress: route.stunAddress,
    exchange: (offer) => exchangeAssist(reconnect, route.routeId, offer, cancelled),
    cancelled: cancelled,
  );
}

/// 使用被连接电脑邀请中给出的服务。认证后即使打洞失败，后续也只能使用已配对身份。
Future<Link> dialRelayDirect(
  ClientHandshake Function() reconnect,
  HostRelay relay,
  Future<void> cancelled, {
  ClientHandshake Function()? invitation,
  void Function(HostHello)? paired,
}) => dialWebRtc(
  reconnect,
  stunUrl: relay.url,
  stunAddress: relay.stunAddress,
  exchange: (offer) => exchangeAssist(
    invitation ?? reconnect,
    relay.routeId,
    offer,
    cancelled,
    endpoint: relay.url,
    service: true,
    paired: paired,
  ),
  cancelled: cancelled,
);

/// IK 握手、一次 offer 和 answer 后立即关闭。这里没有业务 Hello，也不订阅消息。
Future<String> exchangeAssist(
  ClientHandshake Function() reconnect,
  String routeId,
  String offer,
  Future<void> cancelled, {
  String endpoint = _official,
  bool service = false,
  void Function(HostHello)? paired,
}) async {
  final protocol = service ? 'tenon-relay.v1' : 'tenon-assist.v1';
  final path = service ? '/signal' : '/assist/client';
  final (:channel, :abort, :stopPing) = openSocket(Uri.parse('$endpoint$path'), protocols: [protocol, routeId]);
  var closed = false;
  void close() {
    if (closed) return;
    closed = true;
    abort();
    channel.sink.close().ignore();
  }

  unawaited(cancelled.then((_) => close()));
  try {
    await channel.ready.timeout(const Duration(seconds: 8));
    if (closed || channel.protocol != protocol) throw DialFailure.unreachable;
    final (host, link) = await handshake(
      (incoming: channel.stream, send: channel.sink.add, close: close),
      reconnect(),
      stopPing: stopPing,
    );
    paired?.call(host);
    link.send(
      Request(
        requestId: 'open',
        command: OpenDirectChannel(offer: offer),
      ),
    );
    final message = decodeMessage(await link.messages.first.timeout(const Duration(seconds: 10)));
    if (message case Response(requestId: 'open', result: DirectChannelAnswer(:final answer))) return answer;
    throw DialFailure.handshake;
  } on WebSocketChannelException catch (error) {
    throw isRateLimited(error, signal: service) ? DialFailure.relayLimited : DialFailure.unreachable;
  } finally {
    close();
  }
}
