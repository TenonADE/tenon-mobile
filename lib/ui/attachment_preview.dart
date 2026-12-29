import 'dart:convert';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/session_images.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'round_button.dart';
import 'theme.dart';
import 'tokens.gen.dart';

typedef PreviewFile = ({String name, Future<Uint8List> Function() load});

String fileName(String name) {
  final base = name
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'[\x00-\x1f\x7f:*?"<>|\u202a-\u202e\u2066-\u2069]'), '_')
      .trim();
  return base.isEmpty || base == '.' || base == '..' ? 'attachment' : base;
}

// 工具内嵌图有时只给标题。分享面板按文件后缀识别图片。
String _imageName(String name, Uint8List bytes) {
  final safe = fileName(name);
  if (imagePath.hasMatch(safe)) return safe;
  final head = String.fromCharCodes(bytes.take(12));
  if (head.startsWith('\x89PNG\r\n\x1a\n')) return '$safe.png';
  if (head.startsWith('\xff\xd8\xff')) return '$safe.jpg';
  if (head.startsWith('GIF8')) return '$safe.gif';
  if (head.startsWith('RIFF') && head.endsWith('WEBP')) return '$safe.webp';
  return safe;
}

String readProblem(Strings strings, Object error, {bool image = false}) {
  if (error is Disconnected) return strings.attachmentOffline;
  if (error == MediaProblem.ordinary) return strings.attachmentRelay;
  if (error == MediaProblem.tooLarge) return strings.attachmentTooLarge;
  if (error is RequestFailed) {
    if (error.isCode('AttachmentNotFound') || error.isCode('NotFound')) return strings.attachmentGone;
    if (error.isCode('PeerUnsupported')) return strings.attachmentUpgrade;
    if (error.isCode('ImageChanged')) return strings.imageChanged;
    if (error.isCode('ImageTooLarge')) return strings.imageTooLarge;
    if (error.isCode('AttachmentTooLarge') || error.isCode('FrameTooLarge')) return strings.attachmentTooLarge;
  }
  return image ? strings.imageFailed : strings.attachmentReadFailed;
}

/// 只建议文件名，位置由系统选择。浏览器按二进制下载，不打开网页。
Future<void> exportFile(BuildContext context, String name, Uint8List bytes, {bool share = false}) async {
  final strings = Strings.of(context);
  final safe = fileName(name);
  try {
    if (share) {
      final box = context.findRenderObject()! as RenderBox;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes)],
          fileNameOverrides: [safe],
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } else if (FilePicker.supportsSaveFileFromStream) {
      await FilePicker.saveFileFromStream(fileName: safe, data: Stream.value(bytes));
    } else {
      // file_picker 的浏览器下载要求扩展名。
      final needsExtension = kIsWeb && !RegExp(r'.\.[^.]+$').hasMatch(safe);
      await FilePicker.saveFile(fileName: needsExtension ? '$safe.bin' : safe, bytes: bytes);
    }
  } catch (error) {
    if (!context.mounted) return;
    final denied =
        error is PlatformException &&
        RegExp(
          'denied|permission|EACCES|not permitted',
          caseSensitive: false,
        ).hasMatch('${error.code} ${error.message}');
    final message = share
        ? strings.imageShareFailed
        : denied
        ? strings.attachmentDenied
        : strings.attachmentSaveFailed;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(
          label: strings.retry,
          onPressed: () {
            if (context.mounted) exportFile(context, name, bytes, share: share);
          },
        ),
      ),
    );
  }
}

void openPreview(BuildContext context, List<PreviewFile> files, {int index = 0, bool text = false}) {
  Navigator.of(
    context,
    rootNavigator: true,
  ).push<void>(MaterialPageRoute(builder: (_) => _Preview(files, index, text)));
}

class _Preview extends StatefulWidget {
  const _Preview(this.files, this.index, this.text);
  final List<PreviewFile> files;
  final int index;
  final bool text;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  late int _index = widget.index;
  PreviewFile get _file => widget.files[_index];
  late Future<Uint8List> _data = _file.load();
  final _zoom = TransformationController();
  Offset? _drag;
  bool _saving = false;

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  void _move(int by) {
    setState(() {
      _index = (_index + by) % widget.files.length;
      _data = _file.load();
      _zoom.value = Matrix4.identity();
    });
  }

  Future<void> _save(Uint8List bytes, {bool share = false}) async {
    setState(() => _saving = true);
    final name = widget.text ? _file.name : _imageName(_file.name, bytes);
    await exportFile(context, name, bytes, share: share);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final many = widget.files.length > 1;
    final strings = Strings.of(context);
    final colors = context.colors;
    final sizes = context.sizes;
    final name = fileName(_file.name);
    return CallbackShortcuts(
      bindings: {
        if (many) ...{
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _move(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _move(1),
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: colors.app,
          body: SafeArea(
            child: FutureBuilder(
              key: ObjectKey(_data),
              future: _data,
              builder: (context, snapshot) {
                final bytes = snapshot.data;
                final ready = bytes != null && !_saving;
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: SpaceTokens.space12,
                        vertical: SpaceTokens.space8,
                      ),
                      child: Row(
                        spacing: SpaceTokens.space8,
                        children: [
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: sizes.ui(colors.textPrimary),
                            ),
                          ),
                          if (!widget.text && !kIsWeb)
                            RoundButton(
                              LineIcons.uploadSimple,
                              label: strings.imageShare,
                              onPressed: ready ? () => _save(bytes, share: true) : null,
                            ),
                          RoundButton(
                            LineIcons.downloadSimple,
                            label: strings.save,
                            onPressed: ready ? () => _save(bytes) : null,
                          ),
                          RoundButton(LineIcons.x, label: strings.imageClose, onPressed: () => Navigator.pop(context)),
                        ],
                      ),
                    ),
                    Expanded(
                      child: switch (snapshot) {
                        AsyncSnapshot(error: final error?) => Center(
                          child: TextButton(
                            onPressed: () => _move(0),
                            child: Text(
                              '${readProblem(strings, error)} · ${strings.retry}',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                        AsyncSnapshot(data: final data?) => widget.text ? _text(data) : _picture(data, name, many),
                        _ => const Center(child: Spinner()),
                      },
                    ),
                    if (many)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: SpaceTokens.space16,
                        children: [
                          RoundButton(LineIcons.caretLeft, label: strings.imagePrevious, onPressed: () => _move(-1)),
                          Text('${_index + 1} / ${widget.files.length}', style: sizes.meta(colors.textSecondary)),
                          RoundButton(LineIcons.caretRight, label: strings.imageNext, onPressed: () => _move(1)),
                        ],
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  // InteractiveViewer 独占手势。只有从原始大小开始且全程单指的横滑才翻页。
  Widget _picture(Uint8List bytes, String name, bool many) => InteractiveViewer(
    transformationController: _zoom,
    maxScale: 8,
    onInteractionStart: (event) {
      _drag = many && event.pointerCount == 1 && _zoom.value.getMaxScaleOnAxis() <= 1 ? Offset.zero : null;
    },
    onInteractionUpdate: (event) {
      if (event.pointerCount != 1 || event.scale != 1) _drag = null;
      if (_drag != null) _drag = _drag! + event.focalPointDelta;
    },
    onInteractionEnd: (_) {
      final drag = _drag;
      if (drag != null && drag.dx.abs() > context.sizes.button && drag.dx.abs() > drag.dy.abs()) {
        _move(drag.dx < 0 ? 1 : -1);
      }
    },
    child: SizedBox.expand(
      child: Image.memory(
        bytes,
        fit: BoxFit.contain,
        semanticLabel: name,
        errorBuilder: (context, _, _) => Center(child: Text(Strings.of(context).imageInvalid)),
      ),
    ),
  );

  // 长文本只解码滚到的段落，边界不能截断 UTF-8 字符。
  Widget _text(Uint8List bytes) {
    const chunk = 16 * 1024;
    int boundary(int offset) {
      if (offset >= bytes.length) return bytes.length;
      final limit = max(0, offset - 3);
      while (offset > limit && (bytes[offset] & 0xc0) == 0x80) {
        offset--;
      }
      return offset;
    }

    return SelectionArea(
      child: ListView.builder(
        padding: const EdgeInsets.all(SpaceTokens.space16),
        itemCount: max(1, (bytes.length / chunk).ceil()),
        itemBuilder: (context, i) => Text(
          utf8.decode(
            Uint8List.sublistView(bytes, boundary(i * chunk), boundary((i + 1) * chunk)),
            allowMalformed: true,
          ),
          style: context.sizes.code(context.colors.textBody),
        ),
      ),
    );
  }
}
