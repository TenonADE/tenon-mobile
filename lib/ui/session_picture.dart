import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../connection/connection.dart' show Disconnected, RequestFailed;
import '../l10n/strings.dart';
import '../state/session_images.dart';
import 'attachment_preview.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'load_when_visible.dart';
import 'question_card.dart' show openUrl;
import 'request_rows.dart';
import 'round_button.dart';
import 'theme.dart';

/// 回复、笔记和工具详情共用。外部图片进入视口时请求，路径始终交给对话所在的电脑。
class SessionPicture extends StatelessWidget {
  const SessionPicture({
    super.key,
    required this.name,
    this.path,
    this.url,
    this.replyId,
    this.itemId,
    this.contentIndex,
  });

  final String name;
  final String? path;
  final Uri? url;
  final String? replyId;
  final String? itemId;
  final int? contentIndex;

  @override
  Widget build(BuildContext context) {
    final images = url == null ? RequestScope.of(context).conversation.images : null;
    return _Thumbnail(this, images, key: ValueKey((images, path, url, replyId, itemId, contentIndex)));
  }
}

class _Thumbnail extends StatefulWidget {
  const _Thumbnail(this.picture, this.images, {required super.key});

  final SessionPicture picture;
  final SessionImages? images;

  @override
  State<_Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<_Thumbnail> with LoadWhenVisible {
  Uri? _webImage;
  Uint8List? _bytes;
  String? _version;
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (widget.picture.url == null) _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.picture.url != null && _webImage == null && _bytes == null && !_busy && _error == null) {
      loadWhenVisible(_load);
    }
    if (widget.images != null && RequestScope.of(context).online && _error is Disconnected) _load();
  }

  Future<void> _load({bool original = false}) async {
    if (_busy) return;
    if (kIsWeb && widget.picture.url != null) {
      setState(() => _webImage = widget.picture.url);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picture = widget.picture;
      if (picture.url case final url?) {
        final bytes = await ExternalImages().loadExternalImage(url);
        if (mounted) _bytes = bytes;
      } else {
        final image = await widget.images!.read(
          path: picture.path,
          replyId: picture.replyId,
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
      _error = error;
      _bytes = null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _show(Uint8List data) {
    final picture = widget.picture;
    final path = picture.path ?? picture.url?.pathSegments.lastOrNull;
    final name = path == null || path.isEmpty ? picture.name : path;
    openPreview(context, [(name: name, load: () async => data)]);
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final picture = widget.picture;
    final bytes = _bytes;
    final note = context.sizes.meta(colors.textSecondary);
    final busy = _busy || widget.images != null && _error is Disconnected && RequestScope.of(context).buffering;
    final failed = !busy && _error != null;
    final reason = _error;
    final denied = reason is RequestFailed && reason.isCode('PermissionDenied');
    final error = denied
        ? strings.imageDenied
        : '${failed ? readProblem(strings, reason!, image: true) : strings.imageFailed} · ${strings.retry}';
    final label = failed ? error : strings.imageView(picture.name);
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
              button: !denied,
              excludeSemantics: true,
              child: Material(
                color: colors.code,
                borderRadius: TenonRadius.md,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: busy || denied || (bytes == null && !failed)
                      ? null
                      : bytes == null
                      ? _load
                      : picture.url == null
                      ? () => _load(original: true)
                      : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 132),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (_webImage case final url?)
                          _BrowserImage(url)
                        else if (bytes != null)
                          Image.memory(
                            bytes,
                            fit: BoxFit.contain,
                            cacheWidth: picture.url == null ? null : 420,
                            frameBuilder: picture.url == null
                                ? null
                                : (_, child, frame, _) => frame == null
                                      ? const Center(child: Spinner())
                                      : InkWell(onTap: () => _show(bytes), child: child),
                            errorBuilder: (_, _, _) => TextButton(
                              onPressed: _load,
                              child: Text(error, style: note),
                            ),
                          )
                        else
                          SizedBox(
                            width: double.infinity,
                            height: 132,
                            child: failed
                                ? Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    spacing: 6,
                                    children: [
                                      LineIcon(LineIcons.imageBroken, color: colors.textTertiary),
                                      Text(
                                        error,
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: note,
                                      ),
                                    ],
                                  )
                                : null,
                          ),
                        if (busy) const Positioned.fill(child: Center(child: Spinner())),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // 路径型工具已经在下方显示完整文件名。
            if (picture.itemId == null || picture.contentIndex != null)
              GestureDetector(
                onTap: picture.url == null ? null : () => openUrl(picture.url!, strings, ScaffoldMessenger.of(context)),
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

/// 浏览器直接显示跨域图片，不经 Fetch 读取字节。
class _BrowserImage extends StatefulWidget {
  const _BrowserImage(this.url, {this.full = false});

  final Uri url;
  final bool full;

  @override
  State<_BrowserImage> createState() => _BrowserImageState();
}

class _BrowserImageState extends State<_BrowserImage> {
  int _attempt = 0;

  void _open() {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        backgroundColor: context.colors.app,
        child: SafeArea(
          child: Stack(
            alignment: Alignment.topRight,
            children: [
              Positioned.fill(child: InteractiveViewer(maxScale: 8, child: _BrowserImage(widget.url, full: true))),
              RoundButton(LineIcons.x, label: Strings.of(context).imageClose, onPressed: () => Navigator.pop(context)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    final image = NetworkImage(widget.url.toString(), webHtmlElementStrategy: WebHtmlElementStrategy.prefer);
    return Image(
      image: image,
      key: ValueKey(_attempt),
      fit: BoxFit.contain,
      frameBuilder: (_, child, frame, _) {
        if (frame == null) return const Center(child: Spinner());
        return widget.full ? child : InkWell(onTap: _open, child: child);
      },
      errorBuilder: (_, _, _) => Center(
        child: TextButton(
          onPressed: () async {
            // 失败的图片流也会被缓存，重试前只移除这一张。
            await image.evict();
            if (mounted) setState(() => _attempt++);
          },
          child: Text('${strings.imageFailed} · ${strings.retry}'),
        ),
      ),
    );
  }
}
