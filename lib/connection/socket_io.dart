import 'dart:io';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// 开始连接。返回的函数放弃还没连上的连接，已经连上的不受影响。
///
/// Wi-Fi 切换或电脑休眠时 TCP 不一定立即报告断开，靠 ping 发现。浏览器不开放 ping。
(WebSocketChannel, void Function() abort) openSocket(Uri uri) {
  // 连上之前只有 HttpClient 能关闭连接，所以每次用独立的一个。
  final client = HttpClient();
  return (
    IOWebSocketChannel.connect(uri, pingInterval: const Duration(seconds: 15), customClient: client),
    () => client.close(force: true),
  );
}
