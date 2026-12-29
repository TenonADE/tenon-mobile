import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/picture.dart';
import '../state/session_images.dart';
import 'attachment_preview.dart';
import 'card.dart';
import 'item_rows.dart';
import 'line_icon.dart';
import 'request_rows.dart';
import 'theme.dart';
import 'tokens.gen.dart';

bool _image(Attachment file) =>
    const {'image/png', 'image/jpeg', 'image/gif', 'image/webp', 'image/avif', 'image/bmp'}.contains(file.mimeType);

bool _text(Attachment file) {
  final type = file.mimeType.split(';').first.toLowerCase();
  return type.startsWith('text/') ||
      type.endsWith('+xml') ||
      type.endsWith('+json') ||
      const {'application/json', 'application/xml', 'application/javascript', 'application/yaml'}.contains(type) ||
      RegExp(
        r'\.(txt|md|log|csv|tsv|json|html?|xml|svg|ya?ml|toml|sql|js|css)$',
        caseSensitive: false,
      ).hasMatch(file.name);
}

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  return kb < 1000 ? '${kb.round()} KB' : '${(kb / 1024).toStringAsFixed(1)} MB';
}

LineIconData _icon(Attachment file) {
  final extension = file.name.split('.').last.toLowerCase();
  if (file.mimeType.startsWith('image/')) return LineIcons.fileImage;
  return switch (extension) {
    'zip' || 'gz' || 'tgz' || 'tar' || '7z' || 'rar' => LineIcons.fileZip,
    'csv' || 'tsv' || 'xls' || 'xlsx' || 'numbers' => LineIcons.fileXls,
    'txt' || 'md' || 'pdf' || 'doc' || 'docx' || 'pages' || 'rtf' || 'log' => LineIcons.fileText,
    _ => _text(file) ? LineIcons.fileCode : LineIcons.file,
  };
}

class MessageAttachments extends StatelessWidget {
  const MessageAttachments(this.files, {super.key, this.mine = false});

  final List<Attachment> files;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final images = RequestScope.of(context).conversation.images;
    final pictures = files.where(_image).toList();
    final limit = (pictures.length == 1 ? 7 : 3.5) * SpaceTokens.space32;
    final alignment = mine ? WrapAlignment.end : WrapAlignment.start;
    const gap = SpaceTokens.space8;
    PreviewFile preview(Attachment file) => (name: file.name, load: () => images.attachment(file));
    final group = pictures.map(preview).toList();
    return Column(
      crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      spacing: gap,
      children: [
        if (pictures.isNotEmpty)
          Wrap(
            alignment: alignment,
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final (i, file) in pictures.indexed)
                ConstrainedBox(
                  constraints: BoxConstraints(minWidth: 44, minHeight: 44, maxWidth: limit, maxHeight: limit),
                  child: _Thumbnail(
                    file,
                    images,
                    () => openPreview(context, group, index: i),
                    key: ValueKey((images, file.id, file.size)),
                  ),
                ),
            ],
          ),
        if (pictures.length < files.length)
          Wrap(
            alignment: alignment,
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final (i, file) in files.indexed)
                if (!_image(file)) _FileTile(file, preview(file), key: ValueKey((images, i, file.id))),
            ],
          ),
      ],
    );
  }
}

class _FileTile extends StatefulWidget {
  const _FileTile(this.file, this.preview, {super.key});
  final Attachment file;
  final PreviewFile preview;

  @override
  State<_FileTile> createState() => _FileTileState();
}

class _FileTileState extends State<_FileTile> {
  bool _busy = false;
  Object? _error;

  Future<void> _open() async {
    if (_text(widget.file)) {
      openPreview(context, [widget.preview], text: true);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    // 滚动会重建这一行，保存跟着对话页走，离开对话才作废。
    final page = ModalRoute.of(context)!;
    final name = widget.file.name;
    try {
      final bytes = await widget.preview.load();
      final host = page.subtreeContext;
      if (page.isCurrent && host != null && host.mounted) await exportFile(host, name, bytes);
    } catch (error) {
      _error = error;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sizes = context.sizes;
    final strings = Strings.of(context);
    final file = widget.file;
    return SizedBox(
      width: SpaceTokens.space16 * 15,
      child: CardBox(
        radius: TenonRadius.md,
        child: InkWell(
          onTap: _busy ? null : _open,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: SpaceTokens.space12, vertical: SpaceTokens.space8),
            child: Row(
              spacing: SpaceTokens.space8,
              children: [
                LineIcon(_icon(file), size: sizes.iconToolbar, color: colors.textSecondary),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        fileName(file.name),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sizes.meta(colors.textPrimary),
                      ),
                      Text(_size(file.size), style: sizes.meta(colors.textSecondary)),
                      if (_error case final error?)
                        Text('${readProblem(strings, error)} · ${strings.retry}', style: sizes.meta(colors.error)),
                    ],
                  ),
                ),
                if (_busy)
                  const Spinner()
                else
                  LineIcon(
                    _text(file) ? LineIcons.eye : LineIcons.downloadSimple,
                    size: sizes.icon,
                    color: colors.textTertiary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Thumbnail extends StatefulWidget {
  const _Thumbnail(this.file, this.images, this.open, {super.key});
  final Attachment file;
  final SessionImages images;
  final VoidCallback open;

  @override
  State<_Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<_Thumbnail> {
  // 图片加载后整段对话可能从超出一屏变成一屏内，列表会重建。
  // 同一个附件的占位沿用上次的比例，避免反复撑高列表、重新解码。
  static final _ratios = Expando<double>();

  ScrollNotificationObserverState? _observer;
  ScrollPosition? _scroll;
  ui.Image? _image;
  Object? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 断线时没读到的，连上后重新读。
    if (RequestScope.of(context).online && _error is Disconnected) {
      _error = null;
      _load();
    }
    if (_started) return;
    _stopListening();
    _scroll = Scrollable.maybeOf(context)?.position;
    _scroll?.addListener(_schedule);
    _observer = ScrollNotificationObserver.maybeOf(context);
    _observer?.addListener(_onMetrics);
  }

  // 占位变矮时滚动位置可能没变。Flutter 会在排版后把尺寸通知转成没有位移的更新。
  void _onMetrics(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification &&
        notification.scrollDelta == null &&
        notification.context == _scroll?.context.notificationContext) {
      _checkVisible();
    }
  }

  void _stopListening() {
    _scroll?.removeListener(_schedule);
    _observer?.removeListener(_onMetrics);
    _scroll = null;
    _observer = null;
  }

  void _schedule() => WidgetsBinding.instance.addPostFrameCallback((_) => _checkVisible());

  void _checkVisible() {
    if (!mounted || _started) return;
    final box = context.findRenderObject()! as RenderBox;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport != null) {
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top > viewport.paintBounds.height || top + box.size.height < 0) return;
    }
    _stopListening();
    _load();
  }

  Future<void> _load() async {
    setState(() => _started = true);
    try {
      final bytes = await widget.images.thumbnail(widget.file, () => mounted);
      if (!mounted) return;
      final image = await openPicture(bytes, longest: 512);
      if (!mounted) return image.dispose();
      setState(() => _image = image);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  void dispose() {
    _stopListening();
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = Strings.of(context);
    if (!_started) _schedule();
    final image = _image;
    if (image != null) _ratios[widget.file] = image.width / image.height;
    final thumbnail = Semantics(
      button: true,
      label: strings.imageView(fileName(widget.file.name)),
      child: CardBox(
        radius: TenonRadius.md,
        color: context.colors.code,
        child: InkWell(
          onTap: widget.open,
          child: image != null
              ? RawImage(image: image, fit: BoxFit.contain)
              : Center(
                  child: _error == null || _error is Disconnected && RequestScope.of(context).buffering
                      ? (_started ? const Spinner() : const SizedBox.shrink())
                      : Padding(
                          padding: const EdgeInsets.all(SpaceTokens.space4),
                          child: Text(
                            readProblem(strings, _error!, image: true),
                            textAlign: TextAlign.center,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: context.sizes.meta(context.colors.textSecondary),
                          ),
                        ),
                ),
        ),
      ),
    );
    return AspectRatio(aspectRatio: _ratios[widget.file] ?? 1, child: thumbnail);
  }
}
