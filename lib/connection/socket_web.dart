import 'package:web_socket_channel/web_socket_channel.dart';

/// 网页端不能放弃还没连上的连接，只能等浏览器自己超时，或连上后再关闭。
(WebSocketChannel, void Function() abort) openSocket(Uri uri) => (WebSocketChannel.connect(uri), () {});
