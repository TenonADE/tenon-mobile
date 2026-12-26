import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:tenon_protocol/connection.dart';

import 'connection.dart';
import 'dial.dart';

/// 电脑对同一配对只保留一份待连接的 offer。自动重连、升级直连和手动验证依次协商，
/// 各自持有独立的连接。取消还在等待的任务时，轮到它就直接跳过。
class DirectNegotiations {
  Future<void> _idle = Future.value();

  Future<Link> run(Future<void> cancelled, Future<Link> Function() connect) {
    var stopped = false;
    unawaited(cancelled.then((_) => stopped = true));
    final result = _idle.then((_) {
      if (stopped) throw DialFailure.unreachable;
      return connect();
    });
    // 拨号错误由各自的调用者处理，不能阻塞下一次。
    _idle = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

/// 电脑或这台手机用不了 WebRTC，再试也一样。
class WebRtcUnsupported implements Exception {
  const WebRtcUnsupported();
}

/// 收集候选地址的上限。STUN 没有回应时用已收集到的。
const _gatherLimit = Duration(seconds: 3);

/// 从开始协商到用上的上限。
const _openLimit = Duration(seconds: 30);

/// 发送缓冲到这么多就暂停，与电脑一侧相同。
const _highWater = 256 * 1024;

/// 协商一条 WebRTC 直连，打开后重新做加密握手。规则见 `../protocol/docs/connection.md` 的“WebRTC 直连”。
///
/// [exchange] 把 offer 发给电脑并返回 answer。STUN 用 [stunUrl] 的主机名和它的公网地址，端口固定为 3478。
/// 不支持时抛出 [WebRtcUnsupported]，其余失败抛出 [DialFailure] 或 [ConnectionRejected]。
/// 失败或 [cancelled] 完成时释放全部资源。offer、answer 和库的报错都可能带有地址，不转发也不记日志。
Future<Link> dialWebRtc(
  ClientHandshake Function() startHandshake, {
  required String stunUrl,
  String? stunAddress,
  required Future<String> Function(String offer) exchange,
  required Future<void> cancelled,
  Future<RTCPeerConnection> Function(Map<String, dynamic> configuration) create = createPeerConnection,
}) async {
  final host = Uri.parse(stunUrl).host;
  final RTCPeerConnection connection;
  try {
    connection = await create({
      'iceServers': [
        for (final address in {host.contains(':') ? '[$host]' : host, ?stunAddress}) {'urls': 'stun:$address:3478'},
      ],
    });
  } catch (_) {
    throw const WebRtcUnsupported();
  }
  final channel = _Channel(connection);
  unawaited(cancelled.then((_) => channel.close()));
  final limit = Timer(_openLimit, channel.close);
  try {
    final offer = await channel.offer();
    await channel.accept(await channel.orClosed(exchange(offer)));
    final (_, link) = await handshake((
      incoming: channel.incoming,
      send: channel.send,
      close: channel.close,
    ), startHandshake());
    return link;
  } catch (error) {
    channel.close();
    throw switch (error) {
      RequestFailed() when error.isCode('PeerUnsupported') || error.isCode('DirectChannelUnavailable') =>
        const WebRtcUnsupported(),
      ConnectionRejected() || DialFailure.relayLimited => error,
      _ => DialFailure.unreachable,
    };
  } finally {
    limit.cancel();
  }
}

/// 一个 PeerConnection 和它唯一的 DataChannel，一起释放。
class _Channel {
  _Channel(this._connection) {
    _connection.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        close();
      }
    };
    _connection.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete && !_gathered.isCompleted) _gathered.complete();
    };
    _closed.future.ignore();
  }

  final RTCPeerConnection _connection;
  late final RTCDataChannel _channel;
  final _gathered = Completer<void>();
  final _opened = Completer<void>();

  /// 关闭时以错误完成，让正在等的步骤立即结束。
  final _closed = Completer<Never>();
  final _incoming = StreamController<Uint8List>();
  final _assembler = RecordAssembler();
  Future<void> _sending = Future.value();

  Stream<Uint8List> get incoming => _incoming.stream;

  Future<T> orClosed<T>(Future<T> step) => Future.any([step, _closed.future]);

  /// 建好通道，收集候选地址后给出完整的 offer。
  Future<String> offer() async {
    _channel = await orClosed(_connection.createDataChannel('tenon', RTCDataChannelInit()));
    _channel
      ..onDataChannelState = (state) {
        if (state == RTCDataChannelState.RTCDataChannelOpen && !_opened.isCompleted) _opened.complete();
        if (state == RTCDataChannelState.RTCDataChannelClosed) close();
      }
      ..onMessage = _receive;
    // 库默认会多协商音频和视频，传空表示只要 DataChannel。
    final description = await orClosed(_connection.createOffer(const {}));
    await orClosed(_connection.setLocalDescription(description));
    final limit = Timer(_gatherLimit, () {
      if (!_gathered.isCompleted) _gathered.complete();
    });
    try {
      await orClosed(_gathered.future);
    } finally {
      limit.cancel();
    }
    return (await orClosed(_connection.getLocalDescription()))!.sdp!;
  }

  /// 设好 [answer]，等通道打开。
  Future<void> accept(String answer) async {
    await orClosed(_connection.setRemoteDescription(RTCSessionDescription(answer, 'answer')));
    await orClosed(_opened.future);
  }

  void _receive(RTCDataChannelMessage message) {
    if (_closed.isCompleted) return;
    try {
      final record = message.isBinary ? _assembler.add(message.binary) : throw const FormatException('Unexpected text');
      if (record != null) _incoming.add(record);
    } catch (_) {
      close();
    }
  }

  /// 排队发送。一条消息的分片发完才发下一条。
  void send(Uint8List record) => _sending = _sending.then((_) => _write(record)).catchError((_) => close());

  Future<void> _write(Uint8List record) async {
    for (final fragment in splitRecord(record)) {
      // 不靠缓冲降低的事件，各平台触发的时机不一致。
      while (!_closed.isCompleted && await _channel.getBufferedAmount() >= _highWater) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      if (_closed.isCompleted) return;
      await _channel.send(RTCDataChannelMessage.fromBinary(fragment));
    }
  }

  void close() {
    if (_closed.isCompleted) return;
    _closed.completeError(DialFailure.unreachable);
    unawaited(_incoming.close());
    // 原生端会先关闭它的 DataChannel。
    _connection.dispose().ignore();
  }
}
