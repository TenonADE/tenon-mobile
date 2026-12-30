import 'dart:io';
import 'dart:ui';

import 'package:app_links/app_links.dart';

Stream<String> incomingInvites() {
  if (!Platform.isIOS && !Platform.isAndroid) return const Stream.empty();
  return AppLinks().stringLinkStream.where((link) => link.startsWith('https://app.tenon.fans/pair#'));
}

/// 只有网页版需要。
Future<void> prepareWebPage() async {}

const opensInMobileTab = false;

void onSavedElsewhere(void Function() changed) {}

void reloadPage() {}

void setPageColor(Color color) {}

void setCanGoBack(bool can) {}

/// 能不能连局域网里的 `ws://` 地址。
const canDialLan = true;
