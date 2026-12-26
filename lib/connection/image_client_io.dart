import 'dart:io';

import 'package:http/io_client.dart';

/// 外链图片只能访问公网。与桌面端一样，拒绝回环、内网、保留网段和 IPv6 隧道地址。
bool isPublicImageAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  final a = bytes[0], b = bytes[1], c = bytes[2];
  if (address.type == InternetAddressType.IPv6) {
    return a & 0xe0 == 0x20 &&
        !(a == 0x20 && b == 0x02) &&
        !(a == 0x20 && b == 0x01 && (c == 0 && bytes[3] == 0 || c == 0x0d && bytes[3] == 0xb8));
  }
  return !(a == 0 ||
      a == 10 ||
      a == 127 ||
      a >= 224 ||
      a == 100 && b >= 64 && b <= 127 ||
      a == 169 && b == 254 ||
      a == 172 && b >= 16 && b <= 31 ||
      a == 192 && (b == 168 || b == 0 && (c == 0 || c == 2)) ||
      a == 198 && (b == 18 || b == 19 || b == 51 && c == 100) ||
      a == 203 && b == 0 && c == 113);
}

IOClient createImageClient() {
  final client = HttpClient();
  client.findProxy = (_) => 'DIRECT';
  client.connectionFactory = (uri, _, _) async {
    final addresses = await InternetAddress.lookup(uri.host);
    final target = addresses.where(isPublicImageAddress).firstOrNull;
    if (target == null) throw const FormatException('Non-public image address');
    // 直接连接校验过的 IP，不再次解析。lookup 返回的地址保留原主机名，供 TLS 校验证书。
    return uri.scheme == 'https' ? SecureSocket.startConnect(target, uri.port) : Socket.startConnect(target, uri.port);
  };
  return IOClient(client);
}
