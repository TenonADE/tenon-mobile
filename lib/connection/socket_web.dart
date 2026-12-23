import 'package:web_socket_channel/web_socket_channel.dart';

/// 网页端不能放弃还没连上的连接，只能等浏览器自己超时，或连上后再关闭。
({WebSocketChannel channel, void Function() abort, void Function() stopPing}) openSocket(Uri uri) =>
    (channel: WebSocketChannel.connect(uri), abort: () {}, stopPing: () {});
