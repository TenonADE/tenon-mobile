import 'package:flutter/foundation.dart';
import 'package:tenon_protocol/connection.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

/// 这台手机的长期身份。
class Identity {
  Identity(this.secretKey)
    : hello = ClientHello(clientId: _clientId(secretKey), name: _name, versions: protocolVersions);

  final Uint8List secretKey;
  final ClientHello hello;

  /// 电脑按 clientId 记住公钥，同一个 ID 换了密钥会被拒绝，所以 ID 由公钥算出。
  static String _clientId(Uint8List secretKey) {
    final prefix = publicKeyOf(secretKey).take(12);
    return 'mobile-${[for (final byte in prefix) byte.toRadixString(16).padLeft(2, '0')].join()}';
  }

  /// 显示在电脑的已配对设备里。
  static String get _name => kIsWeb
      ? 'Tenon Web'
      : defaultTargetPlatform == TargetPlatform.iOS
      ? 'iPhone'
      : 'Android';
}
