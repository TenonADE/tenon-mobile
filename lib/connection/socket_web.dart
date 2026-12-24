import 'package:web_socket_channel/web_socket_channel.dart';

/// 网页端不能放弃还没连上的连接，只能等浏览器自己超时，或连上后再关闭。
({WebSocketChannel channel, void Function() abort, void Function() stopPing}) openSocket(
  Uri uri, {
  Iterable<String>? protocols,
}) => (channel: WebSocketChannel.connect(uri, protocols: protocols), abort: () {}, stopPing: () {});

/// 服务器是不是因为连接太频繁而拒绝。浏览器不给出原因，一律当作是，免得越连越久。
bool isRateLimited(WebSocketChannelException error) => true;
