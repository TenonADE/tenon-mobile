import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart' show KeyPairType, SecretKeyData, SimpleKeyPairData, SimplePublicKey;
import 'package:cryptography/dart.dart';
import 'package:tenon_protocol/connection.dart';
// ignore: implementation_imports
import 'package:tenon_protocol/src/connection/noise.dart';
// ignore: implementation_imports
import 'package:tenon_protocol/src/connection/records.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

/// 测试用的电脑一侧：真实的 WebSocket 和 Noise IK 应答，业务回复由 [onMessage] 决定。
class FakeHost {
  String deviceId = 'host';
  FakeHost._(this._server, this._name);

  static Future<FakeHost> start({
    String name = '书房的 Mac',
    String? Function(HttpRequest, List<String>)? protocolSelector,
  }) async {
    final host = FakeHost._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), name);
    host._server.listen(
      (request) async => host._serve(
        await WebSocketTransformer.upgrade(
          request,
          protocolSelector: protocolSelector == null ? null : (offered) => protocolSelector(request, offered),
        ),
      ),
    );
    return host;
  }

  final HttpServer _server;
  final String _name;
  final _secretKey = generateSecretKey();
  final _inviteSecret = Uint8List.fromList(List.generate(16, (i) => i));

  /// 收到的握手首包数，以及其中带邀请的。
  int handshakes = 0;
  int pairings = 0;

  /// 不为 null 时用它拒绝握手。
  ConnectionRejectReason? reject;

  /// 收到配对首包后照常登记，但答复送不到就断开，之后同一份邀请算用过。
  bool loseReply = false;
  bool _inviteUsed = false;

  /// 登记过的客户端 ID。
  final clients = <String>[];
  final sockets = <WebSocket>[];
  void Function(Message message, void Function(Message reply) send)? onMessage;

  String get address => '127.0.0.1:${_server.port}';

  static String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

  /// 其他电脑用来指认它的公钥。
  String get peerId => _encode(publicKeyOf(_secretKey));

  String link({List<String>? addresses, Uint8List? secret}) {
    return 'tenon://pair?v=1&id=$deviceId&pk=$peerId&secret=${_encode(secret ?? _inviteSecret)}'
        '${[
          for (final address in addresses ?? [this.address]) '&addr=$address',
        ].join()}';
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _serve(WebSocket socket) async {
    sockets.add(socket);
    CipherState? receive;
    late void Function(Message) answer;
    await for (final data in socket) {
      final bytes = data as Uint8List;
      if (receive == null) {
        handshakes++;
        if (bytes[1] == 1) pairings++;
        final _Responder responder;
        try {
          responder = _Responder(bytes, _secretKey, derivePairingPsk(_inviteSecret), deviceId);
        } on NoiseProtocolException {
          return socket.close();
        }
        final paired = bytes[1] == 1;
        final reason = paired && _inviteUsed ? ConnectionRejectReason.pairingUsed : reject;
        if (paired && loseReply && !_inviteUsed) {
          _inviteUsed = true;
          return socket.close();
        }
        final (reply, send, opened) = responder.reply(
          reason == null ? HostHello(deviceId: deviceId, name: _name) : ConnectionReject(reason: reason),
        );
        socket.add(reply);
        if (reason != null) return socket.close();
        clients.add(responder.hello.clientId);
        receive = opened;
        _reply = answer = (message) {
          final record = encodeRecord(utf8.encode(jsonEncode(message.toJson())), send);
          try {
            socket.add(record);
          } on StateError {
            // 连接关掉后的回复到不了手机，和真实断线一样丢掉。readyState 要等对方回应才变，靠它判断不准。
          }
        };
      } else {
        onMessage?.call(decodeMessage(jsonDecode(utf8.decode(decodeRecord(bytes, receive))))!, answer);
      }
    }
  }

  late void Function(Message) _reply;

  /// 在最近一条连接上推送。
  void push(Message message) => _reply(message);
}

/// 等到 [ready] 成立，最多 5 秒。
Future<void> until(bool Function() ready) async {
  final watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed > const Duration(seconds: 5)) throw StateError('等待超时');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Noise IK / IKpsk1 的应答方。包里只实现了客户端一侧。
class _Responder {
  _Responder(Uint8List first, Uint8List secretKey, Uint8List psk, String deviceId) : _paired = first[1] == 1 {
    final protocol = 'Noise_IK${_paired ? 'psk1' : ''}_25519_ChaChaPoly_SHA256';
    final name = utf8.encode(protocol);
    _hash = name.length <= 32 ? (Uint8List(32)..setAll(0, name)) : Uint8List.fromList(sha256.convert(name).bytes);
    _chain = _hash;
    _mixHash([...utf8.encode('tenon/connection'), ...first.take(2), if (_paired) ...utf8.encode(deviceId)]);
    _mixHash(publicKeyOf(secretKey));
    _remoteEphemeral = Uint8List.sublistView(first, 2, 34);
    _mixEphemeral(_remoteEphemeral);
    _mixKey(_dh(secretKey, _remoteEphemeral));
    _remoteStatic = _open(Uint8List.sublistView(first, 34, 82));
    _mixKey(_dh(secretKey, _remoteStatic));
    if (_paired) {
      final [chain, hash, key] = hkdf(_chain, psk, 3);
      _chain = chain;
      _mixHash(hash);
      _cipher.initializeKey(key);
    }
    hello = ClientHello.fromJson(jsonDecode(utf8.decode(_open(Uint8List.sublistView(first, 82)))));
  }

  final bool _paired;
  late final ClientHello hello;
  late Uint8List _hash;
  late Uint8List _chain;
  late final Uint8List _remoteEphemeral;
  late final Uint8List _remoteStatic;
  final _cipher = CipherState();

  (Uint8List, CipherState send, CipherState receive) reply(ConnectionPayload payload) {
    final secret = generateSecretKey();
    final ephemeral = publicKeyOf(secret);
    _mixEphemeral(ephemeral);
    _mixKey(_dh(secret, _remoteEphemeral));
    _mixKey(_dh(secret, _remoteStatic));
    final body = _cipher.encrypt(_hash, utf8.encode(jsonEncode(payload.toJson())));
    final [receive, send] = hkdf(_chain, const [], 2);
    return (
      Uint8List.fromList([...ephemeral, ...body]),
      CipherState()..initializeKey(send),
      CipherState()..initializeKey(receive),
    );
  }

  Uint8List _open(Uint8List ciphertext) {
    final plaintext = _cipher.decrypt(_hash, ciphertext);
    _mixHash(ciphertext);
    return plaintext;
  }

  void _mixHash(List<int> data) => _hash = Uint8List.fromList(sha256.convert([..._hash, ...data]).bytes);

  void _mixKey(List<int> input) {
    final [chain, key] = hkdf(_chain, input, 2);
    _chain = chain;
    _cipher.initializeKey(key);
  }

  void _mixEphemeral(Uint8List key) {
    _mixHash(key);
    if (_paired) _mixKey(key);
  }
}

Uint8List _dh(Uint8List secret, Uint8List remote) {
  final shared = DartX25519().sharedSecretSync(
    keyPairData: SimpleKeyPairData(
      secret,
      publicKey: SimplePublicKey(Uint8List(32), type: KeyPairType.x25519),
      type: KeyPairType.x25519,
    ),
    remotePublicKey: SimplePublicKey(remote, type: KeyPairType.x25519),
  );
  return Uint8List.fromList((shared as SecretKeyData).bytes);
}
