import 'dart:io';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// 开始连接。[abort] 放弃还没连上的连接，已经连上的不受影响。
///
/// Wi-Fi 切换或电脑休眠时 TCP 不一定立即报告断开，靠 ping 发现，协商到心跳后用 [stopPing] 停掉。
/// 浏览器不开放 ping。
({WebSocketChannel channel, void Function() abort, void Function() stopPing}) openSocket(
  Uri uri, {
  Iterable<String>? protocols,
}) {
  // 连上之前只有 HttpClient 能关闭连接，所以每次用独立的一个。
  final client = HttpClient();
  final socket = WebSocket.connect(
    '$uri',
    protocols: protocols,
    customClient: client,
  ).then((socket) => socket..pingInterval = const Duration(seconds: 15));
  return (
    channel: IOWebSocketChannel(socket),
    abort: () => client.close(force: true),
    stopPing: () => socket.then((socket) => socket.pingInterval = null),
  );
}

/// 服务器是不是因为连接太频繁而拒绝。
bool isRateLimited(WebSocketChannelException error, {bool signal = false}) => switch (error.inner) {
  WebSocketException(:final httpStatusCode) => httpStatusCode == HttpStatus.tooManyRequests,
  _ => false,
};
