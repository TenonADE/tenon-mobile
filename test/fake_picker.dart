import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';

/// 代替系统的相册，每次都选中 [bytes]。
class FakePicker extends FilePickerPlatform {
  FakePicker(this.bytes);

  Uint8List bytes;
  Exception? failure;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (failure case final error?) throw error;
    return _Photo(bytes);
  }
}

base class _Photo extends PlatformFile {
  _Photo(this._bytes);

  final Uint8List _bytes;

  @override
  Future<Uint8List> readAsBytes() async => _bytes;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
