import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'socket.dart';

enum DialFailure implements Exception {
  /// 所有地址都连不上。
  unreachable,

  /// 有地址能连上，但没有完成握手。邀请被替换、密钥不对时电脑会直接断开。
  handshake,
}

/// 已完成加密握手的连接。
abstract interface class Link {
  /// 解密后的 JSON 消息。出错或结束后连接作废，必须重新拨号。
  Stream<Object?> get messages;
  void send(Message message);

  /// 协商到心跳后停掉 WebSocket 自带的 ping。
  void stopPing();
  void close();
}

/// 同时连接所有地址，按连上的先后逐个握手，返回第一条握手成功的连接。
///
/// 握手不能并行：同一份邀请只能用一次，后到的那条会被当成重复使用。
/// 电脑明确拒绝时抛出 [ConnectionRejected]，其余失败抛出 [DialFailure]。
/// [cancelled] 完成时放弃所有连接，按失败结束。
Future<(HostHello, Link)> dial(
  Iterable<String> addresses,
  ClientHandshake Function() startHandshake, {
  Future<void>? cancelled,
}) async {
  final opened = StreamController<_Socket>();
  final sockets = <_Socket>{};
  var released = false;

  void release() {
    released = true;
    for (final socket in sockets) {
      socket.abort();
      unawaited(socket.channel.sink.close());
    }
  }

  Future<void> connect(String address) async {
    final socket = openSocket(Uri.parse('ws://$address'));
    sockets.add(socket);
    try {
      await socket.channel.ready.timeout(const Duration(seconds: 5));
      opened.add(socket);
    } on Exception {
      // 其他地址可能还能连上，全部失败时由下面统一报告。
      socket.abort();
    }
  }

  unawaited(cancelled?.then((_) => release()));
  unawaited(Future.wait(addresses.toSet().map(connect)).whenComplete(opened.close));
  var failure = DialFailure.unreachable;
  try {
    await for (final socket in opened.stream) {
      if (released) break;
      try {
        final result = await _handshake(socket, startHandshake());
        sockets.remove(socket);
        return result;
      } on ConnectionRejected {
        rethrow;
      } on Exception {
        failure = DialFailure.handshake;
        // 其他地址可能还要等几秒，这条先释放。
        unawaited(socket.channel.sink.close());
      }
    }
    throw failure;
  } finally {
    release();
  }
}

typedef _Socket = ({WebSocketChannel channel, void Function() abort, void Function() stopPing});

Future<(HostHello, Link)> _handshake(_Socket socket, ClientHandshake handshake) async {
  final incoming = StreamIterator(socket.channel.stream);
  socket.channel.sink.add(handshake.firstMessage);
  if (!await incoming.moveNext().timeout(const Duration(seconds: 10))) throw DialFailure.handshake;
  final (host, session) = handshake.finish(_binary(incoming.current));
  return (host, _SecureLink(socket, incoming, session));
}

Uint8List _binary(Object? data) => data is Uint8List ? data : throw const FormatException('Expected a binary message');

class _SecureLink implements Link {
  _SecureLink(this._socket, this._incoming, this._session);

  final _Socket _socket;
  final StreamIterator<Object?> _incoming;
  final SecureSession _session;

  @override
  late final Stream<Object?> messages = _read();

  Stream<Object?> _read() async* {
    while (await _incoming.moveNext()) {
      yield jsonDecode(utf8.decode(_session.open(_binary(_incoming.current))));
    }
  }

  @override
  void send(Message message) => _socket.channel.sink.add(_session.seal(utf8.encode(jsonEncode(message.toJson()))));

  @override
  void stopPing() => _socket.stopPing();

  @override
  void close() => unawaited(_socket.channel.sink.close());
}
