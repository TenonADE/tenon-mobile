import 'package:http/browser_client.dart';

BrowserClient createImageClient() => BrowserClient(requestCredentials: .omit);
