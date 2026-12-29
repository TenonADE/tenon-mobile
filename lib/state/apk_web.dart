import 'dart:async';

import 'android_update.dart';

Future<void> installUpdate(AndroidRelease release, Completer<void> cancel, void Function(double) progress) =>
    throw UnsupportedError('Android only');
