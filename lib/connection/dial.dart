import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'socket.dart';

/// 到电脑的途径，越靠前越优先。
enum Transport {
  direct,

  /// 经 relay 协商出来的 WebRTC 直连。
  webrtc,

  /// 官方只提供信令，业务数据走 WebRTC 直连。
  assist,
  relay,
}

/// 连不上的原因，越靠后越能说明问题。几个地址都失败时取最靠后的。
enum DialFailure implements Exception {
  /// 所有地址都连不上。
  unreachable,

  /// 连不上 relay。
  relayUnreachable,

  /// relay 的连接太多或太频繁，至少隔 1 分钟再试。浏览器分不清是不是连不上，也算在内。
  relayLimited,

  /// relay 不支持这个版本，重试也不会变。
  relayUnsupported,

  /// relay 能连上，但电脑不在线或没有应答。
  offline,

  /// 能连上，但没有完成握手。邀请被替换、密钥不对时电脑会直接断开。
  handshake,
}

/// 已完成加密握手的连接。
abstract interface class Link {
  /// 直连用的地址，经 relay 或 WebRTC 时为 null。
  String? get address;

  /// 解密后的 JSON 消息。出错或结束后连接作废，必须重新拨号。
  Stream<Object?> get messages;
  void send(Message message);

  /// 协商到心跳后停掉 WebSocket 自带的 ping。
  void stopPing();
  void close();
}

/// relay 最多等电脑 10 秒，之后才给出原因，手机要等得更久。
const relayTimeout = Duration(seconds: 15);

/// 同时准备所有已知地址和首次配对的信令连接，按连上的先后逐个握手。
///
/// 握手不能并行：同一份邀请只能用一次，后到的那条会被当成重复使用。
/// 电脑明确拒绝时抛出 [ConnectionRejected]，其余失败抛出 [DialFailure]。
/// [cancelled] 完成时放弃所有连接，按失败结束。[timeout] 不传时直连等 5 秒，relay 等 [relayTimeout]。
Future<(HostHello, Link)> dial(
  Iterable<String> addresses,
  ClientHandshake Function() startHandshake, {
  HostRelay? relay,
  bool pairingSignal = false,
  Future<void>? cancelled,
  Duration? timeout,
}) async {
  if (!pairingSignal && relay != null && addresses.isNotEmpty) throw ArgumentError('Dial direct addresses first');
  final opened = StreamController<_Socket>();
  final sockets = <_Socket>{};
  var released = false;
  var failure = DialFailure.unreachable;
  var limited = false;

  void failed(DialFailure next) {
    if (next == DialFailure.relayLimited) limited = true;
    if (next.index > failure.index) failure = next;
  }

  void release() {
    released = true;
    for (final socket in sockets) {
      socket.abort();
      unawaited(socket.channel.sink.close());
    }
  }

  Future<void> connect(_Socket socket, Duration timeout, DialFailure Function(Exception) explain) async {
    sockets.add(socket);
    try {
      await socket.channel.ready.timeout(timeout);
      if (pairingSignal && socket.address == null && socket.channel.protocol != 'tenon-relay.v1') {
        failed(DialFailure.relayUnsupported);
        return;
      }
      opened.add(socket);
    } on Exception catch (error) {
      // 其他地址可能还能连上，全部失败时由下面统一报告。
      failed(explain(error));
      socket.abort();
    }
  }

  unawaited(cancelled?.then((_) => release()));
  unawaited(
    Future.wait([
      for (final address in addresses.toSet())
        connect(
          _open(Uri.parse('ws://$address'), address: address),
          timeout ?? const Duration(seconds: 5),
          (_) => DialFailure.unreachable,
        ),
      if (relay != null)
        connect(
          _open(
            Uri.parse('${relay.url}/${pairingSignal ? 'signal' : 'client'}'),
            protocols: ['tenon-relay.v1', relay.routeId],
          ),
          timeout ?? (pairingSignal ? const Duration(seconds: 8) : relayTimeout),
          (error) => error is WebSocketChannelException && isRateLimited(error, signal: pairingSignal)
              ? DialFailure.relayLimited
              : DialFailure.relayUnreachable,
        ),
    ]).whenComplete(opened.close),
  );
  try {
    await for (final socket in opened.stream) {
      if (released) break;
      try {
        final result = await handshake(
          (incoming: socket.channel.stream, send: socket.channel.sink.add, close: () => socket.channel.sink.close()),
          startHandshake(),
          address: socket.address,
          stopPing: socket.stopPing,
        );
        sockets.remove(socket);
        return result;
      } on ConnectionRejected {
        rethrow;
      } on Exception {
        failed(_closeReason(socket.channel.closeCode));
        // 其他地址可能还要等几秒，这条先释放。
        unawaited(socket.channel.sink.close());
      }
    }
    throw limited ? DialFailure.relayLimited : failure;
  } finally {
    release();
  }
}

/// relay 拒绝时也会先打开连接，再给出关闭码。关闭码见 `../relay/docs/protocol.md`。
DialFailure _closeReason(int? code) => switch (code) {
  4404 || 4408 => DialFailure.offline,
  4406 => DialFailure.relayUnsupported,
  4430 => DialFailure.relayLimited,
  _ => DialFailure.handshake,
};

typedef _Socket = ({String? address, WebSocketChannel channel, void Function() abort, void Function() stopPing});

_Socket _open(Uri uri, {String? address, Iterable<String>? protocols}) {
  final (:channel, :abort, :stopPing) = openSocket(uri, protocols: protocols);
  return (address: address, channel: channel, abort: abort, stopPing: stopPing);
}

/// 加密之下的通道，收发完整的二进制消息。
typedef Wire = ({Stream<Object?> incoming, void Function(Uint8List message) send, void Function() close});

/// 在刚打开的通道上完成加密握手。失败时由调用方关闭通道。
Future<(HostHello, Link)> handshake(
  Wire wire,
  ClientHandshake handshake, {
  String? address,
  void Function()? stopPing,
}) async {
  final incoming = StreamIterator(wire.incoming);
  wire.send(handshake.firstMessage);
  // 电脑只给已连上的连接 10 秒，等太久会耽误排在后面的。
  if (!await incoming.moveNext().timeout(const Duration(seconds: 5))) throw DialFailure.handshake;
  final (host, session) = handshake.finish(_binary(incoming.current));
  return (host, _SecureLink(wire, incoming, session, address, stopPing));
}

Uint8List _binary(Object? data) => data is Uint8List ? data : throw const FormatException('Expected a binary message');

class _SecureLink implements Link {
  _SecureLink(this._wire, this._incoming, this._session, this.address, this._stopPing);

  final Wire _wire;
  final StreamIterator<Object?> _incoming;
  final SecureSession _session;
  final void Function()? _stopPing;

  @override
  final String? address;

  @override
  late final Stream<Object?> messages = _read();

  Stream<Object?> _read() async* {
    while (await _incoming.moveNext()) {
      yield jsonDecode(utf8.decode(_session.open(_binary(_incoming.current))));
    }
  }

  @override
  void send(Message message) => _wire.send(_session.seal(utf8.encode(jsonEncode(message.toJson()))));

  @override
  void stopPing() => _stopPing?.call();

  @override
  void close() => _wire.close();
}
