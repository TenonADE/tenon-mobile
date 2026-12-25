import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/picture.dart';
import 'place_icon.dart';
import 'project_face.dart';
import 'segments.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 从底部弹出，改一个项目的名称和头像。
Future<void> showProjectSheet(BuildContext context, Computer computer, Project project) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 640),
  builder: (_) => _ProjectSheet(computer, project),
);

/// 头像样式。没改过头像时是空的文字。
enum _Kind { text, icon, emoji, image }

const _emoji = '📊📝📚💰🛒📷🎨🎮🎵🌐📱🤖🧪🔧🚀🏠🔒🌱💡⭐🐳🍀🔥🎯';

// 检查器不认识 Extended_Pictographic，运行时支持。
// ignore: valid_regexps
final _emojiPattern = RegExp(r'[\p{Extended_Pictographic}\p{Regional_Indicator}\u20e3]', unicode: true);

class _ProjectSheet extends StatefulWidget {
  const _ProjectSheet(this.computer, this.project);

  final Computer computer;
  final Project project;

  @override
  State<_ProjectSheet> createState() => _ProjectSheetState();
}

class _ProjectSheetState extends State<_ProjectSheet> {
  late final Project _project = widget.project;
  late final _name = TextEditingController(text: _project.name);
  final _text = TextEditingController();
  final _otherEmoji = TextEditingController();
  late _Kind _kind;
  String? _icon;
  String? _emojiPicked;
  late String? _color = avatarGradients.containsKey(_project.color) ? _project.color : null;

  /// 新选的图片，和从里面裁出来的结果。
  ({ui.Image image, Crop crop})? _photo;
  ({Uint8List bytes, int size})? _encoded;
  int _encoding = 0;

  /// 打开时的头像，没变就不发。
  late final (_Kind, String?) _before = _look;
  late final String? _colorBefore = _color;
  bool _busy = false;
  String? _failure;
  String? _imageFailure;

  Computer get _computer => widget.computer;

  /// 旧版电脑会忽略 `avatar` 和 `color` 却回答成功，不能发。
  bool get _rich => _computer.client.supports((features) => features.projectAvatars);

  /// 头像样式和取值。图片只有新选的才有取值。
  (_Kind, String?) get _look => (
    _kind,
    switch (_kind) {
      _Kind.text => _text.text.trim(),
      _Kind.icon => _icon,
      _Kind.emoji => _emojiPicked,
      _Kind.image => null,
    },
  );

  @override
  void initState() {
    super.initState();
    switch ((_project.avatar, _project.icon)) {
      case (TextAvatar(:final text), _):
        _kind = _Kind.text;
        _text.text = text;
      case (AvatarImage(), _):
        _kind = _Kind.image;
      case (null, EmojiIcon(:final emoji)):
        _kind = _Kind.emoji;
        _emojiPicked = emoji;
      case (null, BuiltinIcon(:final name)):
        _kind = _Kind.icon;
        _icon = name;
      case (null, null):
        _kind = _Kind.text;
    }
    _before;
    _colorBefore;
  }

  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    _otherEmoji.dispose();
    _photo?.image.dispose();
    super.dispose();
  }

  void _pick(_Kind kind) => setState(() {
    _kind = kind;
    if (kind == _Kind.icon) _icon ??= 'code';
    if (kind == _Kind.emoji) _emojiPicked ??= _emoji.characters.first;
  });

  void _reset() => setState(() {
    _kind = _Kind.text;
    _text.clear();
    _color = null;
    _dropPhoto();
  });

  void _dropPhoto() {
    _photo?.image.dispose();
    _photo = null;
    _encoded = null;
    _encoding++;
  }

  Future<void> _pickImage() async {
    final strings = Strings.of(context);
    try {
      final file = await FilePicker.pickFile(type: FileType.image);
      if (file == null) return;
      final image = await openPicture(await file.readAsBytes(), longest: 2048);
      if (!mounted) return image.dispose();
      setState(() {
        _dropPhoto();
        _imageFailure = null;
        _photo = (image: image, crop: centerOf(image));
      });
      await _encode();
    } on Exception {
      if (mounted) setState(() => _imageFailure = strings.imageUnreadable);
    }
  }

  void _crop(Crop crop) {
    final (:image, crop: _) = _photo!;
    setState(() => _photo = (image: image, crop: clampCrop(image, crop)));
  }

  /// 拖动停下后重新压缩，之前没压完的作废。
  Future<void> _encode() async {
    final (:image, :crop) = _photo!;
    final turn = ++_encoding;
    setState(() => _encoded = null);
    // 压缩途中可能换了图片或关掉弹层，用自己的一份。
    final own = image.clone();
    final result = await encodeAvatar(own, crop);
    own.dispose();
    if (mounted && turn == _encoding) setState(() => _encoded = result);
  }

  /// 有没有可以保存的。换了图片要等压缩完。
  bool get _ready =>
      _name.text.trim().isNotEmpty &&
      (_kind != _Kind.image || (_photo == null ? _project.avatar is AvatarImage : _encoded != null));

  /// 只发改过的，没有要改的为 null。
  UpdateProject? _update() {
    final name = _name.text.trim();
    final changed = _look != _before || _photo != null && _kind == _Kind.image;
    final reset = _kind == _Kind.text && _text.text.trim().isEmpty && changed;
    final recolored = _rich && _color != _colorBefore;
    if (name == _project.name && !changed && !recolored) return null;
    const none = Nullable<Never>(null);
    return UpdateProject(
      projectId: _project.id,
      name: name == _project.name ? null : Nullable(name),
      icon: !changed
          ? null
          : switch (_kind) {
              _Kind.icon => Nullable(BuiltinIcon(name: _icon!)),
              _Kind.emoji => Nullable(EmojiIcon(emoji: _emojiPicked!)),
              _Kind.text when reset => none,
              _ => null,
            },
      avatar: !changed || !_rich
          ? null
          : switch (_kind) {
              _Kind.text when reset => none,
              _Kind.text => Nullable(TextAvatar(text: _text.text.trim())),
              _Kind.image => Nullable(AvatarUpload(data: base64Encode(_encoded!.bytes))),
              _ => null,
            },
      // 恢复默认时三项都清掉。
      color: recolored || (_rich && reset && _color == null) ? Nullable(_color) : null,
    );
  }

  Future<void> _save() async {
    final strings = Strings.of(context);
    final navigator = Navigator.of(context);
    final update = _update();
    if (update == null) return navigator.pop();
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await _computer.client.request<Project>(update);
      if (mounted) navigator.pop();
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _failure = error is Disconnected ? strings.changeInterrupted : strings.changeFailed('$error');
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_computer, _name, _text]),
    builder: (context, _) {
      final strings = Strings.of(context);
      final colors = context.colors;
      final name = _computer.host.name;
      final locked = _computer.status != ConnectionStatus.open
          ? strings.editOffline(name)
          : !_computer.client.supports((features) => features.displaySettings)
          ? strings.editUnsupported(name)
          : null;
      final enabled = locked == null && !_busy;
      return Padding(
        padding: EdgeInsets.only(top: 8, bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(
                      MaterialLocalizations.of(context).cancelButtonLabel,
                      style: const TextStyle(fontWeight: FontWeight.w400),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      strings.editProject,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.sizes.title(colors.textPrimary),
                    ),
                  ),
                  TextButton(onPressed: enabled && _ready ? _save : null, child: Text(strings.save)),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.fromLTRB(12, 4, 12, MediaQuery.paddingOf(context).bottom + 12),
                children: [
                  if (locked ?? _failure case final text?)
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: locked == null ? colors.errorSurface : colors.waitingSurface,
                          borderRadius: TenonRadius.lg,
                        ),
                        child: Text(text, style: context.sizes.meta(colors.textPrimary)),
                      ),
                    ),
                  Center(child: _preview()),
                  const SizedBox(height: 16),
                  AbsorbPointer(
                    absorbing: !enabled,
                    child: ExcludeFocus(
                      excluding: !enabled,
                      child: Opacity(
                        opacity: enabled ? 1 : 0.5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 12,
                          children: [
                            _nameCard(context),
                            _faceCard(context),
                            _Card(
                              child: TextButton(
                                onPressed: _reset,
                                child: Text(strings.resetAvatar, style: const TextStyle(fontWeight: FontWeight.w400)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  /// 照现在填的样子画头像。
  Widget _preview() {
    const size = 92.0;
    if (_photo case (:final image, :final crop) when _kind == _Kind.image) {
      return SizedBox.square(
        dimension: size,
        child: ClipOval(child: CustomPaint(painter: _FacePainter(image, crop))),
      );
    }
    final text = _text.text.trim();
    final draft = Project(
      id: _project.id,
      deviceId: _project.deviceId,
      name: _name.text.trim().isEmpty ? _project.name : _name.text.trim(),
      path: _project.path,
      color: _color,
      icon: switch (_kind) {
        _Kind.icon => BuiltinIcon(name: _icon!),
        _Kind.emoji => EmojiIcon(emoji: _emojiPicked!),
        _ => null,
      },
      avatar: switch (_kind) {
        _Kind.text when text.isNotEmpty => TextAvatar(text: text),
        _Kind.image => switch (_project.avatar) {
          final AvatarImage image => image,
          _ => null,
        },
        _ => null,
      },
    );
    return ProjectFace(draft, size: size, image: _computer.imageOf(draft));
  }

  Widget _nameCard(BuildContext context) {
    final colors = context.colors;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Input(Strings.of(context).name, _name, hint: _project.name, maxLength: 200),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              _project.path,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.sizes.code(colors.textTertiary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _faceCard(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    // 不能改文字时，没选图标就是默认头像，仍列出图标。
    final shown = _rich || _kind == _Kind.emoji ? _kind : _Kind.icon;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Segments(
              {
                for (final kind in _rich ? _Kind.values : const [_Kind.icon, _Kind.emoji])
                  kind: strings.avatarKind(kind.name),
              },
              selected: shown,
              onChanged: _pick,
            ),
          ),
          // 切换样式时下面的内容不移位。
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 208),
            child: switch (shown) {
              _Kind.text => _textPanel(context),
              _Kind.icon => _grid([
                for (final MapEntry(key: name, value: (icon, _)) in PlaceIcon.choices.entries)
                  _Choice(
                    label: strings.iconName(name),
                    selected: _kind == _Kind.icon && _icon == name,
                    onTap: () => setState(() {
                      _kind = _Kind.icon;
                      _icon = name;
                    }),
                    child: Icon(
                      icon,
                      size: 22,
                      color: _kind == _Kind.icon && _icon == name ? colors.link : colors.textSecondary,
                    ),
                  ),
              ]),
              _Kind.emoji => _emojiPanel(context),
              _Kind.image => _imagePanel(context),
            },
          ),
          if (_rich)
            _colors(context)
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Text(strings.avatarOutdated, style: context.sizes.meta(colors.textSecondary)),
            ),
        ],
      ),
    );
  }

  /// 每行八个，每个的点击范围不小于 44。
  static Widget _grid(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i += 8)
          Row(children: [for (final child in children.skip(i).take(8)) Expanded(child: child)]),
      ],
    ),
  );

  Widget _textPanel(BuildContext context) {
    final strings = Strings.of(context);
    final auto = faceLetters(_name.text.trim().isEmpty ? _project.name : _name.text.trim());
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          _Input(
            strings.avatarText,
            _text,
            hint: auto,
            filled: true,
            onChanged: (text) {
              // 输入法还在拼的先不截短。
              if (_text.value.composing.isValid) return;
              final short = text.trimLeft().characters.take(2).toString();
              if (short != text) {
                _text.value = TextEditingValue(
                  text: short,
                  selection: TextSelection.collapsed(offset: short.length),
                );
              }
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(strings.avatarTextHint(auto), style: context.sizes.meta(context.colors.textTertiary)),
          ),
        ],
      ),
    );
  }

  Widget _emojiPanel(BuildContext context) {
    final strings = Strings.of(context);
    return Column(
      spacing: 8,
      children: [
        _grid([
          for (final emoji in _emoji.characters)
            _Choice(
              label: emoji,
              selected: _emojiPicked == emoji,
              onTap: () => setState(() {
                _otherEmoji.clear();
                _emojiPicked = emoji;
              }),
              child: Text(emoji, textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 23, height: 1.2)),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _Input(
            strings.otherEmoji,
            _otherEmoji,
            hint: strings.otherEmojiHint,
            filled: true,
            onChanged: (text) {
              // 只留最后输入的那个表情，输入法还在拼的先不动。
              final emoji = text.characters.where(_emojiPattern.hasMatch).lastOrNull;
              if (_otherEmoji.value.composing.isValid) return;
              if (emoji == null) return _otherEmoji.clear();
              setState(() => _emojiPicked = emoji);
              _otherEmoji.value = TextEditingValue(
                text: emoji,
                selection: TextSelection.collapsed(offset: emoji.length),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _imagePanel(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final note = context.sizes.meta(colors.textSecondary);
    final photo = _photo;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (photo == null)
            Material(
              color: colors.field,
              borderRadius: TenonRadius.lg,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _pickImage,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 148),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 4,
                    children: [
                      Icon(PhosphorIcons.image, size: 24, color: colors.textSecondary),
                      Text(
                        _project.avatar is AvatarImage ? strings.changePhoto : strings.pickPhoto,
                        style: context.sizes.ui(colors.link, weight: FontWeight.w600),
                      ),
                      Text(strings.photoFormats, style: note),
                    ],
                  ),
                ),
              ),
            )
          else
            Row(
              spacing: 14,
              children: [
                _CropArea(photo.image, photo.crop, onChanged: _crop, onDone: _encode),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 4,
                    children: [
                      Text(strings.zoom, style: note),
                      SliderTheme(
                        data: SliderThemeData(
                          activeTrackColor: colors.link,
                          inactiveTrackColor: colors.field,
                          thumbColor: colors.link,
                          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                        ),
                        child: Slider(
                          min: 1,
                          max: maxZoom,
                          value: photo.crop.zoom,
                          onChanged: (zoom) => _crop((center: photo.crop.center, zoom: zoom)),
                          onChangeEnd: (_) => _encode(),
                          semanticFormatterCallback: (value) => '${strings.zoom} ${value.toStringAsFixed(1)}×',
                        ),
                      ),
                      Text(strings.cropHint, style: note),
                      Text(switch (_encoded) {
                        null => strings.compressing,
                        (:final bytes, :final size) => strings.compressed(size, (bytes.length / 1024).ceil()),
                      }, style: note),
                      TextButton(
                        onPressed: _pickImage,
                        style: TextButton.styleFrom(backgroundColor: colors.field, foregroundColor: colors.textPrimary),
                        child: Text(strings.changePhoto),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          if (_imageFailure case final failure?)
            Semantics(liveRegion: true, child: Text(failure, style: context.sizes.meta(colors.error))),
        ],
      ),
    );
  }

  /// 背景色，图片盖住了背景，不能选。
  Widget _colors(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final off = _kind == _Kind.image;
    void pick(String? color) => setState(() => _color = color);
    return Opacity(
      opacity: off ? 0.4 : 1,
      child: AbsorbPointer(
        absorbing: off,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 12, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.avatarBackground,
                      style: context.sizes.meta(colors.textSecondary, weight: FontWeight.w600),
                    ),
                  ),
                  Semantics(
                    selected: _color == null,
                    child: TextButton(
                      onPressed: off ? null : () => pick(null),
                      style: TextButton.styleFrom(
                        backgroundColor: _color == null ? colors.selected : colors.field,
                        foregroundColor: _color == null ? colors.link : colors.textSecondary,
                      ),
                      child: Text(strings.avatarAuto),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
              child: Row(
                children: [
                  for (final MapEntry(key: name, value: [top, bottom]) in avatarGradients.entries)
                    Expanded(
                      child: Semantics(
                        button: true,
                        enabled: !off,
                        selected: _color == name,
                        label: strings.avatarColor(name),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => pick(name),
                          child: SizedBox(
                            height: 44,
                            child: Center(
                              child: Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [top, bottom],
                                  ),
                                ),
                                foregroundDecoration: _color == name
                                    ? BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(color: bottom, width: 2, strokeAlign: 3),
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Material(color: context.colors.raised, borderRadius: TenonRadius.lg, clipBehavior: Clip.antiAlias, child: child);
}

/// 前面带名称的一行输入框。
class _Input extends StatelessWidget {
  const _Input(this.label, this.controller, {this.hint, this.maxLength, this.filled = false, this.onChanged});

  final String label;
  final TextEditingController controller;
  final String? hint;
  final int? maxLength;
  final bool filled;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return TextField(
      controller: controller,
      onChanged: onChanged,
      maxLength: maxLength,
      autocorrect: false,
      textInputAction: TextInputAction.done,
      style: context.sizes.ui(colors.textPrimary),
      decoration: InputDecoration(
        prefixIcon: Padding(
          padding: EdgeInsets.only(left: filled ? 12 : 16, right: 10),
          child: Text(label, style: context.sizes.ui(colors.textSecondary)),
        ),
        prefixIconConstraints: const BoxConstraints(),
        hintText: hint,
        hintStyle: TextStyle(color: colors.textTertiary),
        counterText: '',
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 13),
        filled: filled,
        fillColor: colors.field,
        border: const OutlineInputBorder(borderRadius: TenonRadius.md, borderSide: BorderSide.none),
        focusedBorder: filled
            ? OutlineInputBorder(
                borderRadius: TenonRadius.md,
                borderSide: BorderSide(color: colors.link, width: 2),
              )
            : null,
      ),
    );
  }
}

/// 图标或表情里的一个。
class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.selected, required this.onTap, required this.child});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? colors.selected : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: TenonRadius.md,
          side: selected ? BorderSide(color: colors.link, width: 2) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(height: 44, child: Center(child: child)),
        ),
      ),
    );
  }
}

/// 拖动选取范围，双指缩放。圆里是成品，圆外压暗，能看到会裁掉什么。
class _CropArea extends StatefulWidget {
  const _CropArea(this.image, this.crop, {required this.onChanged, required this.onDone});

  final ui.Image image;
  final Crop crop;
  final ValueChanged<Crop> onChanged;
  final VoidCallback onDone;

  @override
  State<_CropArea> createState() => _CropAreaState();
}

class _CropAreaState extends State<_CropArea> {
  static const _size = Size(176, 148);
  double _zoomBefore = 1;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: TenonRadius.md,
    child: RawGestureDetector(
      key: const ValueKey('crop'),
      // 弹层和列表也想要竖向拖动，按下就归这里。
      gestures: {
        _Grab: GestureRecognizerFactoryWithHandlers<_Grab>(
          _Grab.new,
          (recognizer) => recognizer
            ..onStart = ((_) => _zoomBefore = widget.crop.zoom)
            ..onUpdate = _move
            ..onEnd = ((_) => widget.onDone()),
        ),
      },
      child: CustomPaint(size: _size, painter: _CropPainter(widget.image, widget.crop)),
    ),
  );

  void _move(ScaleUpdateDetails details) {
    final scale = cropSide(widget.image, widget.crop) / _size.height;
    widget.onChanged((center: widget.crop.center - details.focalPointDelta * scale, zoom: _zoomBefore * details.scale));
  }
}

class _Grab extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _CropPainter extends CustomPainter {
  const _CropPainter(this.image, this.crop);

  final ui.Image image;
  final Crop crop;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.height / cropSide(image, crop);
    final middle = size.center(Offset.zero);
    final whole = Size(image.width.toDouble(), image.height.toDouble());
    canvas
      ..clipRect(Offset.zero & size)
      ..drawColor(Colors.black, BlendMode.src)
      ..drawImageRect(
        image,
        Offset.zero & whole,
        (middle - crop.center * scale) & whole * scale,
        Paint()..filterQuality = FilterQuality.medium,
      );
    final circle = Rect.fromCircle(center: middle, radius: size.height / 2 - 1);
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addOval(circle),
        Paint()..color = const Color(0x99000000),
      )
      ..drawOval(
        circle,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white,
      );
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.image != image || old.crop != crop;
}

class _FacePainter extends CustomPainter {
  const _FacePainter(this.image, this.crop);

  final ui.Image image;
  final Crop crop;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawImageRect(
    image,
    cropRect(image, crop),
    Offset.zero & size,
    Paint()..filterQuality = FilterQuality.medium,
  );

  @override
  bool shouldRepaint(_FacePainter old) => old.image != image || old.crop != crop;
}
