import 'package:web_socket_channel/web_socket_channel.dart';

/// 网页端不能放弃还没连上的连接，只能等浏览器自己超时，或连上后再关闭。
({WebSocketChannel channel, void Function() abort, void Function() stopPing}) openSocket(
  Uri uri, {
  Iterable<String>? protocols,
}) => (channel: WebSocketChannel.connect(uri, protocols: protocols), abort: () {}, stopPing: () {});

/// 浏览器不区分 404 和 429。旧实例缺少信令入口时仍要尝试一次业务通道，
/// 该入口也不可达时再等一分钟，避免反复拨号。
bool isRateLimited(WebSocketChannelException error, {bool signal = false}) => !signal;
