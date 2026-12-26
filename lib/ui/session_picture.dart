import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/session_images.dart';
import 'item_rows.dart';
import 'request_rows.dart';
import 'round_button.dart';
import 'theme.dart';

/// 回复和工具详情共用。网址必须点过才请求，路径始终交给对话所在的电脑。
class SessionPicture extends StatelessWidget {
  const SessionPicture({super.key, required this.name, this.path, this.url, this.itemId, this.contentIndex});

  final String name;
  final String? path;
  final Uri? url;
  final String? itemId;
  final int? contentIndex;

  @override
  Widget build(BuildContext context) {
    final images = RequestScope.of(context).conversation.images;
    return _Thumbnail(this, images, key: ValueKey((images, path, url, itemId, contentIndex)));
  }
}

class _Thumbnail extends StatefulWidget {
  const _Thumbnail(this.picture, this.images, {required super.key});

  final SessionPicture picture;
  final SessionImages images;

  @override
  State<_Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<_Thumbnail> {
  Uint8List? _bytes;
  String? _version;
  bool _busy = false;
  bool _failed = false;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    if (widget.picture.url == null) _load();
  }

  Future<void> _load({bool original = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final picture = widget.picture;
      if (picture.url case final url?) {
        final bytes = await widget.images.loadExternalImage(url);
        if (mounted) _bytes = bytes;
      } else {
        final image = await widget.images.read(
          path: picture.path,
          itemId: picture.itemId,
          contentIndex: picture.contentIndex,
          version: original ? _version : null,
          active: () => mounted,
        );
        if (!mounted) return;
        if (original) {
          if (ModalRoute.isCurrentOf(context) == true) _show(image.bytes);
        } else {
          _bytes = image.bytes;
          _version = image.version;
        }
      }
    } catch (error) {
      _failed = true;
      _changed = error is RequestFailed && error.isCode('ImageChanged');
      _bytes = null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _show(Uint8List data) {
    final title = widget.picture.name;
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          backgroundColor: context.colors.app,
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Row(
                    spacing: 12,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.sizes.ui(context.colors.textPrimary),
                        ),
                      ),
                      RoundButton(
                        PhosphorIcons.x,
                        label: Strings.of(context).imageClose,
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: InteractiveViewer(
                    maxScale: 8,
                    child: SizedBox.expand(
                      child: Image.memory(
                        data,
                        fit: BoxFit.contain,
                        semanticLabel: title,
                        errorBuilder: (context, _, _) => Center(child: Text(Strings.of(context).imageFailed)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final picture = widget.picture;
    final bytes = _bytes;
    final note = context.sizes.meta(colors.textSecondary);
    final error = '${_changed ? strings.imageChanged : strings.imageFailed} · ${strings.retry}';
    final label = _failed
        ? error
        : picture.url != null && bytes == null
        ? strings.imageExternal(picture.url!.host)
        : strings.imageView(picture.name);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SizedBox(
        width: 208,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Semantics(
              label: label,
              button: true,
              excludeSemantics: true,
              child: Material(
                color: colors.code,
                borderRadius: TenonRadius.md,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _busy
                      ? null
                      : bytes == null
                      ? _load
                      : picture.url != null
                      ? () => _show(bytes)
                      : () => _load(original: true),
                  child: SizedBox(
                    width: double.infinity,
                    height: 132,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (bytes != null)
                          Positioned.fill(
                            child: Image.memory(
                              bytes,
                              fit: BoxFit.contain,
                              cacheWidth: picture.url == null ? null : 420,
                              errorBuilder: (_, _, _) => TextButton(
                                onPressed: _load,
                                child: Text(error, style: note),
                              ),
                            ),
                          )
                        else if (!_busy)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              spacing: 6,
                              children: [
                                Icon(
                                  _failed ? PhosphorIcons.imageBroken : PhosphorIcons.image,
                                  color: colors.textTertiary,
                                ),
                                Text(
                                  label,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: note,
                                ),
                              ],
                            ),
                          ),
                        if (_busy) const Spinner(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // 路径型工具已经在下方显示完整文件名。
            if (picture.itemId == null || picture.contentIndex != null)
              GestureDetector(
                onLongPress: picture.url == null && picture.path == null
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: picture.url?.toString() ?? picture.path!));
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(strings.linkCopied)));
                      },
                child: Text(picture.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: note),
              ),
          ],
        ),
      ),
    );
  }
}
