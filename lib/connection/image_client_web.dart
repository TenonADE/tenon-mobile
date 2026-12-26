import 'package:http/http.dart' as http;

/// 浏览器不能指定连接到校验过的 IP，外部图片只保留链接。
http.Client createImageClient() => throw UnsupportedError('External image preview');
