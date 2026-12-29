import 'dart:convert';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../l10n/strings.dart';
import '../state/picture.dart';
import 'avatar_set.dart';
import 'domo_avatar.dart';
import 'project_sheet.dart';
import 'line_icon.dart';
import 'segments.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 取消弹层不改头像。选“恢复默认”才返回空值。
Future<Nullable<AvatarUpdate>?> pickDomoAvatar(BuildContext context, BuiltinIcon? current) async {
  final set = await AvatarSet.load(DefaultAssetBundle.of(context));
  if (!context.mounted) return null;
  return showModalBottomSheet<Nullable<AvatarUpdate>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _Picker(set, current),
  );
}

class _Picker extends StatefulWidget {
  const _Picker(this.avatars, this.current);
  final AvatarSet avatars;
  final BuiltinIcon? current;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late AvatarFigure _figure = widget.avatars.figure(widget.current?.name);
  late String _category = _figure.category;
  late String? _color = widget.current?.color;
  ui.Image? _image;
  late Crop _crop;
  bool _busy = false;
  bool _failed = false;

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _photo() async {
    try {
      final file = await FilePicker.pickFile(type: FileType.image);
      if (file == null) return;
      final image = await openPicture(await file.readAsBytes(), longest: 2048);
      if (!mounted) return image.dispose();
      setState(() {
        _image?.dispose();
        _image = image;
        _crop = centerOf(image);
        _failed = false;
      });
    } on Exception {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _use() async {
    AvatarUpdate avatar = BuiltinIcon(name: _figure.name, color: _color);
    if (_image?.clone() case final image?) {
      setState(() => _busy = true);
      try {
        avatar = AvatarUpload(data: base64Encode((await encodeAvatar(image, _crop)).bytes));
      } on Exception {
        if (mounted) {
          setState(() {
            _failed = true;
            _busy = false;
          });
        }
        return;
      } finally {
        image.dispose();
      }
    }
    if (mounted) Navigator.pop(context, Nullable(avatar));
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final set = widget.avatars;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(SpaceTokens.space16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: SpaceTokens.space12,
          children: [
            if (_image case final image?) ...[
              AvatarCropArea(
                image,
                _crop,
                onChanged: (crop) => setState(() => _crop = clampCrop(image, crop)),
                onDone: () {},
              ),
              Text(s.cropHint),
            ] else ...[
              Segments(
                {'geo': s.domoGeo, 'wood': s.domoWood},
                selected: _category,
                onChanged: (category) => setState(() => _category = category),
              ),
              Wrap(
                spacing: SpaceTokens.space8,
                runSpacing: SpaceTokens.space8,
                children: [
                  for (final figure in set.figures.where((item) => item.category == _category))
                    IconButton(
                      tooltip: figure.name,
                      isSelected: _figure == figure,
                      style: IconButton.styleFrom(backgroundColor: _figure == figure ? context.colors.selected : null),
                      icon: DomoAvatar(
                        BuiltinIcon(name: figure.name, color: _color),
                        id: figure.name,
                        mood: AvatarMood.idle,
                        size: context.sizes.avatar,
                      ),
                      onPressed: () => setState(() => _figure = figure),
                    ),
                ],
              ),
              Text(s.domoBackground, style: context.sizes.meta(context.colors.textSecondary)),
              Wrap(
                children: [
                  for (final color in set.colors)
                    IconButton(
                      tooltip: color,
                      isSelected: (_color ?? _figure.background) == color,
                      icon: CircleAvatar(
                        radius: SpaceTokens.space16,
                        backgroundColor: set.background(_figure, color, Theme.of(context).brightness),
                        child: (_color ?? _figure.background) == color
                            ? LineIcon(LineIcons.check, size: context.sizes.icon)
                            : null,
                      ),
                      onPressed: () => setState(() => _color = color),
                    ),
                ],
              ),
            ],
            if (_failed) Text(s.imageUnreadable, style: context.sizes.meta(context.colors.error)),
            Wrap(
              children: [
                TextButton(onPressed: _busy ? null : _photo, child: Text(_image == null ? s.pickPhoto : s.changePhoto)),
                TextButton(
                  onPressed: _busy ? null : () => Navigator.pop(context, const Nullable<AvatarUpdate>(null)),
                  child: Text(s.resetAvatar),
                ),
                FilledButton(onPressed: _busy ? null : _use, child: Text(s.save)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
