import 'dart:io';

import 'package:http/io_client.dart';

IOClient createImageClient() {
  final client = HttpClient();
  client.findProxy = (uri) {
    // Dart 会把跳转地址中的用户名和密码转成 Authorization，在发出请求前拦下。
    if (uri.userInfo.isNotEmpty) throw const FormatException('Invalid image URL');
    return HttpClient.findProxyFromEnvironment(uri);
  };
  return IOClient(client);
}
