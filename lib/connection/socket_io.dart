import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Wi-Fi 切换或电脑休眠时 TCP 不一定立即报告断开，靠 ping 发现。浏览器不开放 ping。
WebSocketChannel openSocket(Uri uri) => IOWebSocketChannel.connect(uri, pingInterval: const Duration(seconds: 15));
