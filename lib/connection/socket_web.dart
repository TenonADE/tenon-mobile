import 'package:web_socket_channel/web_socket_channel.dart';

WebSocketChannel openSocket(Uri uri) => WebSocketChannel.connect(uri);
