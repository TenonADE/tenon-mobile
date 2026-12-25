import 'dart:async';
import 'dart:convert';

import 'package:tenon_mobile/connection/dial.dart';
// ignore: implementation_imports
import 'package:tenon_protocol/src/connection/records.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

/// 测试用的连接：记下发出的消息，回复由测试给出。
class FakeLink implements Link {
  FakeLink({this.address});

  @override
  final String? address;

  final _incoming = StreamController<Object?>();
  final sent = <Message>[];
  bool closed = false;

  /// WebSocket 自带的 ping 还开着。
  bool pinging = true;

  @override
  Stream<Object?> get messages => _incoming.stream;

  /// 超过一帧的上限时和真实连接一样抛出。
  @override
  void send(Message message) {
    recordLength(utf8.encode(jsonEncode(message.toJson())).length);
    sent.add(message);
  }

  @override
  void stopPing() => pinging = false;

  @override
  void close() {
    closed = true;
    unawaited(_incoming.close());
  }

  void receive(Message message) => _incoming.add(message.toJson());
  void receiveJson(Object? json) => _incoming.add(json);
  void drop() => _incoming.close();
  void fail() => _incoming.addError(const FormatException('坏帧'));

  /// 最近一次 [C] 命令的请求。
  Request request<C extends Command>() => sent.whereType<Request>().lastWhere((item) => item.command is C);
  void reply<C extends Command>(CommandResult result) =>
      receive(Response(requestId: request<C>().requestId, result: result));
}

/// 只能直连的拨号。
Future<Link>? Function(Transport, Future<void>) directOnly(Future<Link> Function() connect) =>
    (transport, _) => transport == Transport.direct ? connect() : null;

const welcome = Welcome(
  versions: protocolVersions,
  version: 4,
  features: PeerFeatures(questionBatches: true, fileSearch: true, snapshotPaging: true),
);

/// 不支持任何可选能力的旧版电脑。
const oldWelcome = Welcome(versions: protocolVersions, version: 4);
