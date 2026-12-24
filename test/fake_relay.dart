import 'dart:async';
import 'dart:io';

import 'package:tenon_protocol/tenon_protocol.dart';

/// 测试用的 relay：按 `../relay/docs/protocol.md` 的手机端规则接到 [upstream]，或给出拒绝的关闭码。
class FakeRelay {
  FakeRelay._(this._server) {
    _server.listen(_serve);
  }

  static Future<FakeRelay> start() async => FakeRelay._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  static final routeId = 'rt-${'a' * 52}';

  final HttpServer _server;

  /// 接到的电脑地址。
  String? upstream;

  /// 不为 null 时先打开连接，再用它关闭。
  int? closeCode;

  /// 不为 null 时不升级，直接回应这个 HTTP 状态。
  int? httpStatus;

  /// 收到的连接数。
  int clients = 0;
  final sockets = <WebSocket>[];

  /// 最近一条连接上，电脑发往手机的转发。
  late StreamSubscription<Object?> _replies;

  HostRelay get route => HostRelay(url: 'ws://127.0.0.1:${_server.port}', routeId: routeId);

  /// 接在邀请链接后面的参数。
  String get query => '&relay=${Uri.encodeQueryComponent(route.url)}&route=$routeId';

  Future<void> _serve(HttpRequest request) async {
    clients++;
    if (request.uri.path != '/client' ||
        request.headers.value('sec-websocket-protocol')?.replaceAll(' ', '') != 'tenon-relay.v1,$routeId') {
      request.response.statusCode = HttpStatus.badRequest;
      return request.response.close();
    }
    if (httpStatus case final status?) {
      request.response.statusCode = status;
      return request.response.close();
    }
    final host = upstream == null ? null : await WebSocket.connect('ws://$upstream');
    final phone = await WebSocketTransformer.upgrade(request, protocolSelector: (_) => 'tenon-relay.v1');
    sockets.add(phone);
    if (host == null) return phone.close(closeCode ?? 4404);
    phone.listen(host.add, onDone: host.close);
    _replies = host.listen(phone.add, onDone: () => phone.close(4411));
  }

  /// 断开手机最近的一条连接。电脑可能还在回复，先停掉转发，不能再往关闭的连接里写。
  Future<void> drop() {
    _replies.onData(null);
    return sockets.last.close();
  }

  Future<void> close() => _server.close(force: true);
}
