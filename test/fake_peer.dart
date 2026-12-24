import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:tenon_protocol/connection.dart';

/// 测试用的 PeerConnection。[upstream] 不为 null 时，收到 answer 后打开通道，接到那台模拟电脑。
class FakePeer extends RTCPeerConnection {
  FakePeer({this.upstream, this.gathers = true});

  final String? upstream;

  /// 收集候选地址能不能结束。
  final bool gathers;
  final channel = FakeChannel();
  late final Map<String, dynamic> configuration;
  Map<String, dynamic>? offerConstraints;
  String? answer;
  bool disposed = false;

  Future<RTCPeerConnection> create(Map<String, dynamic> configuration) async {
    this.configuration = configuration;
    return this;
  }

  @override
  Future<RTCDataChannel> createDataChannel(String label, RTCDataChannelInit init) async {
    channel.init = init;
    return channel;
  }

  @override
  Future<RTCSessionDescription> createOffer([Map<String, dynamic> constraints = const {'默认': true}]) async {
    offerConstraints = constraints;
    return RTCSessionDescription('没有候选地址', 'offer');
  }

  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {
    if (gathers) scheduleMicrotask(() => onIceGatheringState?.call(.RTCIceGatheringStateComplete));
  }

  @override
  Future<RTCSessionDescription?> getLocalDescription() async => RTCSessionDescription('收集好的 offer', 'offer');

  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {
    answer = description.sdp;
    if (upstream case final address?) await channel.connect(address);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await channel.socket?.close();
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 缓冲按 [drain] 的速度清空，超过 [capacity] 时和浏览器一样报错。
class FakeChannel extends RTCDataChannel {
  static const capacity = 256 * 1024 + maxFragmentBytes;

  late RTCDataChannelInit init;
  WebSocket? socket;
  final _assembler = RecordAssembler();
  int buffered = 0;
  int maxBuffered = 0;

  /// 每毫秒发出的字节数，0 表示卡住。
  int drain = 1 << 20;
  final fragments = <int>[];

  Future<void> connect(String address) async {
    socket = await WebSocket.connect('ws://$address');
    socket!.listen((data) => splitRecord(data as Uint8List).forEach(receive), onDone: closeRemotely);
    onDataChannelState?.call(.RTCDataChannelOpen);
  }

  void receive(Uint8List fragment) => onMessage?.call(RTCDataChannelMessage.fromBinary(fragment));

  void closeRemotely() => onDataChannelState?.call(.RTCDataChannelClosed);

  @override
  Future<int> getBufferedAmount() async => buffered;

  @override
  Future<void> send(RTCDataChannelMessage message) async {
    final bytes = message.binary;
    fragments.add(bytes.length);
    buffered += bytes.length;
    if (buffered > maxBuffered) maxBuffered = buffered;
    if (buffered > capacity) throw StateError('缓冲已满');
    unawaited(_flush(bytes.length));
    if (_assembler.add(bytes) case final record?) socket!.add(record);
  }

  Future<void> _flush(int bytes) async {
    if (drain == 0) return;
    await Future<void>.delayed(Duration(milliseconds: (buffered / drain).ceil()));
    buffered -= bytes;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
