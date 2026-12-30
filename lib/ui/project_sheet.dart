import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import '../connection/daemon_client.dart';
import '../l10n/strings.dart';
import '../state/computer.dart';
import '../state/picture.dart';
import 'line_icon.dart';
import 'place_icon.dart';
import 'plugin_toggle.dart';
import 'project_background.dart';
import 'project_face.dart';
import 'section.dart';
import 'segments.dart';
import 'theme.dart';
import 'tokens.gen.dart';

Future<void> showProjectSheet(BuildContext context, Computer computer, Project project) =>
    _showDisplaySheet(context, computer, project);

Future<void> showComputerSheet(BuildContext context, Computer computer) => _showDisplaySheet(context, computer, null);

Future<void> _showDisplaySheet(BuildContext context, Computer computer, Project? project) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 640),
  builder: (_) => _DisplaySheet(computer, project),
);

/// 添加和编辑共用表单，只有添加流程可以返回目录页。
Widget projectSetupForm(Computer computer, ProjectPreview preview, VoidCallback onBack, String? parent) =>
    _DisplaySheet(computer, preview.project, preview: preview, onBack: onBack, parent: parent);

enum _Kind { automatic, text, icon, emoji, image }

const _emoji = '📊📝📚💰🛒📷🎨🎮🎵🌐📱🤖🧪🔧🚀🏠🔒🌱💡⭐🐳🍀🔥🎯';

// 检查器不认识 Extended_Pictographic，运行时支持。
// ignore: valid_regexps
final _emojiPattern = RegExp(r'[\p{Extended_Pictographic}\p{Regional_Indicator}\u20e3]', unicode: true);

class _DisplaySheet extends StatefulWidget {
  const _DisplaySheet(this.computer, this.project, {this.preview, this.onBack, this.parent});

  final ProjectPreview? preview;
  final VoidCallback? onBack;
  final String? parent;

  final Computer computer;
  final Project? project;

  @override
  State<_DisplaySheet> createState() => _DisplaySheetState();
}

class _DisplaySheetState extends State<_DisplaySheet> {
  bool get _device => widget.project == null;
  Project get _project => widget.project!;
  late String _initialName = widget.project?.name ?? _computer.host.name;
  late final _name = TextEditingController(text: _initialName);
  final _text = TextEditingController();
  final _otherEmoji = TextEditingController();
  late _Kind _kind;
  _Kind? _tab;
  String _source = 'auto';
  List<ProjectAvatarCandidate>? _options;
  bool _previewFailed = false;

  bool get _adding => widget.preview != null;
  ProjectAvatarCandidate? get _candidate =>
      _source == 'auto' ? _options?.firstOrNull : _options?.where((item) => item.source == _source).firstOrNull;

  Future<void> _inspect() async {
    try {
      final preview = await _computer.client.request<ProjectPreview>(PreviewProject(path: _project.path));
      if (mounted) setState(() => _options = preview.candidates);
    } on Exception {
      if (mounted) setState(() => _previewFailed = true);
    }
  }

  String? _icon;
  String? _emojiPicked;

  late ProjectAvatarShape _shape = widget.project?.avatarShape ?? ProjectAvatarShape.circle;
  late ProjectLetterColor? _letterColor = widget.project?.letterColor;
  late ProjectImageBackground? _background = widget.project?.imageBackground;
  // 读回的方图只有重新裁剪过才需要上传。
  ({ui.Image image, Crop crop, bool transparent, bool changed})? _photo;
  ({Uint8List bytes, int size})? _encoded;
  int _encoding = 0;
  String? _originalImageId;

  /// 打开时的头像，没变就不发。
  late (_Kind, String?) _before;
  bool _busy = false;
  String? _failure;
  String? _imageFailure;
  final _pluginChanges = <String, bool>{};

  bool get _pluginsSupported =>
      _computer.client.supports((f) => f.plugins) && _computer.client.supports((f) => f.projectPlugins);

  Widget _plugins(Strings s) {
    final client = _computer.client;
    if (!_pluginsSupported || client.ordinary) {
      return _Card(child: SettingRow(s.plugin, description: client.ordinary ? s.domoRelay : s.projectPluginsOld));
    }
    if (_computer.pluginError case final error?) {
      return _Card(child: SettingRow(s.plugin, description: s.injectedFailed(error)));
    }
    final plugins = _computer.plugins.where(bindable);
    final current = _computer.projects.where((p) => p.id == _project.id).firstOrNull ?? _project;
    Widget toggle(PluginInfo plugin) {
      final id = plugin.manifest.id;
      final auto = plugin.autoBind == true;
      final blocked = auto
          ? s.domoPluginEverywhere
          : plugin.enabled
          ? null
          : plugin.builtin != true
          ? s.domoPluginOff
          : client.supports((f) => f.builtinPlugins)
          ? null
          : s.domoOutdated;
      final saved = current.pluginIds?.contains(id) == true;
      return PluginToggle(
        id,
        plugin,
        checked: auto || (_pluginChanges[id] ?? saved),
        description: blocked,
        onChanged: blocked != null
            ? null
            : (on) => setState(() {
                if (on == saved) {
                  _pluginChanges.remove(id);
                } else {
                  _pluginChanges[id] = on;
                }
              }),
      );
    }

    return plugins.isEmpty
        ? const SizedBox.shrink()
        : _Card(child: Column(children: [for (final p in plugins) toggle(p)]));
  }

  /// 项目尚未登记时，用预览的初始设置。编辑时合并其他端刚刚保存的插件。
  Future<List<String>> _savePlugins(Computer computer, Project before, Strings s) async {
    final fresh = !_adding;
    final client = computer.client;
    final changes = Map.of(_pluginChanges);
    for (final entry in changes.entries) {
      final plugin = computer.plugin(entry.key);
      if (plugin == null || plugin.autoBind == true || !bindable(plugin)) {
        throw Exception(s.domoPluginMissing);
      }
      if (!entry.value || plugin.enabled) continue;
      if (plugin.builtin != true || !client.supports((f) => f.builtinPlugins)) throw Exception(s.domoPluginOff);
      await client.request<PluginInfo>(SetPluginEnabled(pluginId: entry.key, enabled: true));
    }
    final project = fresh
        ? (await client.request<ListProjectsResult>(const ListProjects())).projects
              .firstWhere((p) => p.id == before.id, orElse: () => throw Exception(s.toolProjectRemoved))
        : before;
    final ids = {...?project.pluginIds};
    for (final entry in changes.entries) {
      if (entry.value) {
        ids.add(entry.key);
      } else {
        ids.remove(entry.key);
      }
    }
    return ids.toList();
  }

  Computer get _computer => widget.computer;

  /// 旧版电脑会忽略 `avatar` 却回答成功，不能发。
  bool get _rich => !_device && _computer.client.supports((features) => features.projectAvatars);

  /// 头像样式和取值。图片只有新选的才有取值。
  (_Kind, String?) get _look => (
    _kind,
    switch (_kind) {
      _Kind.automatic => _source,
      _Kind.text => _text.text.trim(),
      _Kind.icon => _icon,
      _Kind.emoji => _emojiPicked,
      _Kind.image => null,
    },
  );

  @override
  void initState() {
    super.initState();
    _loadIcon();
    _options = widget.preview?.candidates;
    if (!_adding && !_device && _computer.projectSetup) unawaited(_inspect());
    if (_device) _computer.addListener(_syncDevice);
    if (_kind == _Kind.image) {
      _computer.addListener(_readSavedPhoto);
      _readSavedPhoto();
    }
  }

  // 别处改名或换图标时，只更新用户还没改的那一项。
  void _syncDevice() {
    if (_name.text == _initialName) {
      _initialName = _computer.host.name;
      if (_name.text != _initialName) _name.text = _initialName;
    }
    if (_look == _before) _loadIcon();
  }

  void _loadIcon() {
    if (widget.project?.avatarSource case final source?) {
      _kind = _Kind.automatic;
      _source = source;
      _before = _look;
      return;
    }
    switch ((widget.project?.avatar, _device ? _computer.icon : _project.icon)) {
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
        _kind = _device ? _Kind.icon : _Kind.automatic;
        _icon = null;
    }
    _before = _look;
  }

  @override
  void dispose() {
    if (_device) _computer.removeListener(_syncDevice);
    _computer.removeListener(_readSavedPhoto);
    _name.dispose();
    _text.dispose();
    _otherEmoji.dispose();
    _photo?.image.dispose();
    super.dispose();
  }

  void _pick(_Kind kind) => setState(() {
    _kind = kind;
    if (kind == _Kind.emoji) _emojiPicked ??= _emoji.characters.first;
  });

  void _reset({bool initials = false}) => setState(() {
    if (_device) {
      _name.clear();
      _kind = _Kind.icon;
      _icon = _emojiPicked = null;
      _otherEmoji.clear();
      return;
    }
    _kind = _Kind.automatic;
    _tab = _Kind.automatic;
    _source = initials ? 'initials' : 'auto';
    _text.clear();
    _dropPhoto();
  });

  void _dropPhoto() {
    _imageFailure = null;
    _photo?.image.dispose();
    _photo = null;
    _originalImageId = null;
    _encoded = null;
    _encoding++;
  }

  // 图片可能晚于列表到达。重开时只读一次，改底色不用再传整张图片。
  void _readSavedPhoto() {
    final bytes = _computer.imageOf(_project);
    if (bytes == null) return;
    _computer.removeListener(_readSavedPhoto);
    if (_kind == _Kind.image && _photo == null) unawaited(_loadPhoto(bytes, saved: true));
  }

  Future<void> _pickImage() async {
    try {
      final file = await FilePicker.pickFile(type: FileType.image);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (mounted) await _loadPhoto(bytes, saved: false);
    } on Exception {
      if (mounted) setState(() => _imageFailure = Strings.of(context).imageUnreadable);
    }
  }

  Future<void> _loadPhoto(Uint8List bytes, {required bool saved}) async {
    final turn = ++_encoding;
    ui.Image? pending;
    try {
      final image = pending = await openPicture(bytes, longest: 2048);
      final transparent = await imageTransparency(image);
      if (!mounted || turn != _encoding || saved && _kind != _Kind.image) return;
      final crop = projectCrop(image, transparent: transparent, saved: saved);
      setState(() {
        _dropPhoto();
        _kind = _Kind.image;
        _text.clear();
        if (saved) {
          _originalImageId = (_project.avatar as AvatarImage).id;
        } else {
          _background = null;
        }
        _photo = (image: image, crop: crop, transparent: transparent, changed: !saved);
      });
      pending = null;
      if (!saved) await _encode();
    } on Exception {
      if (mounted && turn == _encoding) setState(() => _imageFailure = Strings.of(context).imageUnreadable);
    } finally {
      pending?.dispose();
    }
  }

  void _crop(Crop crop) {
    final (:image, :transparent, crop: _, changed: _) = _photo!;
    setState(() {
      _photo = (
        image: image,
        crop: clampCrop(image, crop, transparent: transparent),
        transparent: transparent,
        changed: true,
      );
      _encoding++;
      _encoded = null;
    });
  }

  /// 拖动停下后重新压缩，之前没压完的作废。
  Future<void> _encode() async {
    final photo = _photo!;
    if (!photo.changed) return;
    final turn = ++_encoding;
    final own = photo.image.clone();
    try {
      final result = await encodeAvatar(own, photo.crop, preserveAlpha: photo.transparent);
      if (mounted && turn == _encoding) {
        setState(() {
          _imageFailure = null;
          _encoded = result;
        });
      }
    } on Exception {
      if (mounted && turn == _encoding) setState(() => _imageFailure = Strings.of(context).imageUnreadable);
    } finally {
      own.dispose();
    }
  }

  /// 有没有可以保存的。换了图片要等压缩完。
  bool get _ready =>
      _device ||
      _name.text.trim().isNotEmpty &&
          (_initialName == _name.text.trim() || _name.text.trim().runes.length <= 200) &&
          (_kind != _Kind.text || _text.text.trim().isNotEmpty && _text.text.trim().runes.length <= 32) &&
          (_kind != _Kind.image || (_photo?.changed == true ? _encoded != null : _project.avatar is AvatarImage));

  /// 只发改过的，没有要改的为 null。
  Command? _update() {
    final name = _name.text.trim();
    final uploaded = _kind == _Kind.image && _photo?.changed == true;
    final changed = _look != _before || uploaded;
    final shapeChanged = _shape != (widget.project?.avatarShape ?? ProjectAvatarShape.circle);
    final colorChanged = _letterColor != widget.project?.letterColor;
    final backgroundChanged =
        _kind == _Kind.image &&
        _computer.projectSetup &&
        _photo?.transparent == true &&
        (uploaded || _background != _project.imageBackground);
    final reset = _kind == _Kind.automatic && !_computer.projectSetup;
    if (!_adding &&
        name == _initialName &&
        !changed &&
        !shapeChanged &&
        !colorChanged &&
        !backgroundChanged &&
        _pluginChanges.isEmpty) {
      return null;
    }
    if (_device) {
      return UpdateDevice(
        name: name == _initialName ? null : Nullable(name.isEmpty ? null : name),
        icon: changed ? Nullable(_deviceIcon) : null,
      );
    }
    const none = Nullable<Never>(null);
    return UpdateProject(
      projectId: _project.id,
      name: name == _project.name ? null : Nullable(name),
      avatarSource: changed && _kind == _Kind.automatic && !reset ? _source : null,
      expectedAvatarId: _computer.projectSetup && (uploaded || backgroundChanged) ? _originalImageId : null,
      avatarShape: shapeChanged ? _shape : null,
      letterColor: colorChanged ? Nullable(_letterColor) : null,
      imageBackground: backgroundChanged ? Nullable(_background) : null,
      icon: !changed
          ? null
          : switch (_kind) {
              _Kind.icon => Nullable(BuiltinIcon(name: _icon!)),
              _Kind.emoji => Nullable(EmojiIcon(emoji: _emojiPicked!)),
              _Kind.automatic when reset => none,
              _ => null,
            },
      avatar: !changed || !_rich
          ? null
          : switch (_kind) {
              _Kind.automatic when reset => none,
              _Kind.text => Nullable(TextAvatar(text: _text.text.trim())),
              _Kind.image => Nullable(AvatarUpload(data: base64Encode(_encoded!.bytes))),
              _ => null,
            },
    );
  }

  Future<void> _save() async {
    final strings = Strings.of(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final update = _update();
    if (update == null) return navigator.pop();
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final computer = _computer;
      if (_device) {
        await computer.client.request<Device>(update);
      } else {
        final before = _project;
        final adding = _adding;
        final parent = widget.parent;
        final change = update as UpdateProject;
        if (_pluginChanges.isNotEmpty && (!_pluginsSupported || computer.client.ordinary)) {
          throw Exception(strings.domoOutdated);
        }
        final ids = _pluginChanges.isEmpty ? null : await _savePlugins(computer, before, strings);
        if (adding) {
          final project = await computer.addProject(
            before.path,
            settings: ProjectSettings(
              name: change.name,
              icon: change.icon,
              avatar: change.avatar,
              avatarSource: change.avatarSource,
              avatarShape: change.avatarShape,
              letterColor: change.letterColor,
              imageBackground: change.imageBackground,
              pluginIds: ids,
            ),
          );
          if (parent != null) computer.choices.rememberParent(computer.host.id, parent);
          if (mounted) navigator.pop(project);
          return;
        }
        await computer.client.request<Project>(
          UpdateProject(
            projectId: before.id,
            expectedAvatarId: change.expectedAvatarId,
            name: change.name,
            icon: change.icon,
            avatar: change.avatar,
            avatarSource: change.avatarSource,
            avatarShape: change.avatarShape,
            letterColor: change.letterColor,
            imageBackground: change.imageBackground,
            pluginIds: ids,
          ),
        );
      }
      if (mounted) navigator.pop();
    } on Exception catch (error) {
      if (!mounted) {
        if (messenger.mounted) messenger.showSnackBar(SnackBar(content: Text(strings.changeFailed('$error'))));
        return;
      }
      setState(() {
        _busy = false;
        if (_device) {
          _name.text = _initialName = _computer.host.name;
          _otherEmoji.clear();
          _loadIcon();
        }
        _failure = switch (error) {
          Disconnected() => strings.changeInterrupted,
          RequestFailed() when error.isCode('ProjectAvatarChanged') => strings.projectImageChanged,
          _ => strings.changeFailed('$error'),
        };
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
          ? (_device ? strings.computerEditOffline : strings.editOffline(name))
          : !_computer.client.supports((features) => features.displaySettings) || _adding && !_computer.projectSetup
          ? strings.editUnsupported(name)
          : null;
      final enabled = locked == null && !_busy;
      final titleStyle = context.sizes.title(colors.textPrimary);
      // 放不下标题和两侧按钮时，标题移到下一行。
      final stacked =
          MediaQuery.sizeOf(context).width < MediaQuery.textScalerOf(context).scale(titleStyle.fontSize!) * 20;
      final title = Text(
        _device ? strings.computerEditTitle : strings.editProject,
        textAlign: TextAlign.center,
        maxLines: stacked ? null : 1,
        overflow: stacked ? null : TextOverflow.ellipsis,
        style: titleStyle,
      );
      return Padding(
        padding: EdgeInsets.only(top: 8, bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: TextButton(
                      onPressed: _busy ? null : widget.onBack ?? () => Navigator.pop(context),
                      child: _adding
                          ? Semantics(
                              label: MaterialLocalizations.of(context).backButtonTooltip,
                              child: LineIcon(LineIcons.arrowLeft, size: context.sizes.iconToolbar),
                            )
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                MaterialLocalizations.of(context).cancelButtonLabel,
                                style: const TextStyle(fontWeight: FontWeight.w400),
                              ),
                            ),
                    ),
                  ),
                  if (!stacked) Expanded(flex: 3, child: title),
                  Flexible(
                    child: TextButton(
                      onPressed: enabled && _ready ? _save : null,
                      child: FittedBox(fit: BoxFit.scaleDown, child: Text(_adding ? strings.addProject : strings.save)),
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.fromLTRB(12, 4, 12, MediaQuery.paddingOf(context).bottom + 12),
                children: [
                  if (stacked)
                    Padding(
                      padding: const EdgeInsets.only(bottom: SpaceTokens.space12),
                      child: title,
                    ),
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
                            if (!_device) _plugins(strings),
                            if (_device || _kind != _Kind.automatic || _source != 'auto')
                              _Card(
                                child: TextButton(
                                  onPressed: _reset,
                                  child: Text(
                                    _device ? strings.computerReset : strings.resetAvatar,
                                    style: const TextStyle(fontWeight: FontWeight.w400),
                                  ),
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

  DisplayIcon? get _deviceIcon => _kind == _Kind.emoji
      ? EmojiIcon(emoji: _emojiPicked!)
      : _icon == null
      ? null
      : BuiltinIcon(name: _icon!);

  /// 照现在填的样子画头像。
  Widget _preview() {
    if (_device) {
      final size = context.sizes.avatar;
      return PlaceIcon(_deviceIcon, fallback: 'server', size: size, glyph: size);
    }
    const size = 92.0;
    if (_photo case final photo? when _kind == _Kind.image) {
      return SizedBox.square(
        dimension: size,
        child: ClipOval(
          child: ColoredBox(
            color: imageFill(_background),
            child: CustomPaint(painter: _FacePainter(photo.image, photo.crop)),
          ),
        ),
      );
    }
    final image = _kind == _Kind.automatic ? _candidate?.image : null;
    final draft = _draft;
    return ProjectFace(draft, size: size, image: image == null ? _computer.imageOf(draft) : base64Decode(image.data));
  }

  // 形状选项和大头像使用同一份编辑中的内容。
  Project get _draft {
    final text = _text.text.trim();
    final option = _kind == _Kind.automatic ? _candidate : null;
    final keep = _options == null && _look == _before;
    return Project(
      id: _project.id,
      deviceId: _project.deviceId,
      name: _name.text.trim().isEmpty ? _project.name : _name.text.trim(),
      path: _project.path,
      avatarShape: _shape,
      letterColor: _letterColor,
      imageBackground: _kind == _Kind.image ? _background : null,
      avatarSource: _kind == _Kind.automatic ? _source : null,
      icon: switch (_kind) {
        _Kind.automatic => option?.icon ?? (keep ? _project.icon : null),
        _Kind.icon => BuiltinIcon(name: _icon!),
        _Kind.emoji => EmojiIcon(emoji: _emojiPicked!),
        _ => null,
      },
      avatar: switch (_kind) {
        _Kind.automatic => option?.image == null ? (keep ? _project.avatar : null) : AvatarImage(id: option!.image!.id),
        _Kind.text when text.isNotEmpty => TextAvatar(text: text),
        _Kind.image => switch (_project.avatar) {
          final AvatarImage image => image,
          _ => null,
        },
        _ => null,
      },
    );
  }

  Widget _nameCard(BuildContext context) {
    final colors = context.colors;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Input(Strings.of(context).name, _name, hint: _device ? null : _project.name, maxLength: 200),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _device
                ? Text(Strings.of(context).computerNameHint, style: context.sizes.meta(colors.textSecondary))
                : Text(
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

  _Kind get _shownKind => _device
      ? _kind
      : _tab ??
            switch (_kind) {
              _Kind.emoji => _Kind.automatic,
              _Kind.image => _Kind.text,
              _ => _kind,
            };

  Widget _faceCard(BuildContext context) {
    final strings = Strings.of(context);
    final colors = context.colors;
    final shown = _shownKind;
    final editing = !_device && _computer.projectSetup && shown == _kind;
    final letters =
        editing &&
        switch (_kind) {
          _Kind.automatic => _source == 'initials' || _options != null && _candidate == null,
          _Kind.text => _text.text.trim().isNotEmpty,
          _ => false,
        };
    final draft = editing ? _draft : null;
    final shapePicker = draft != null && (letters || draft.icon is BuiltinIcon)
        ? ShapePicker(project: draft, onChanged: (shape) => setState(() => _shape = shape))
        : null;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Segments<_Kind>(
              {
                if (_device) ...{
                  _Kind.icon: strings.avatarKind('icon'),
                  _Kind.emoji: strings.avatarKind('emoji'),
                } else ...{
                  _Kind.automatic: strings.avatarKind('automatic'),
                  _Kind.icon: strings.avatarKind('icon'),
                  if (_rich) _Kind.text: strings.avatarKind('custom'),
                },
              },
              selected: shown,
              onChanged: _device ? _pick : (kind) => setState(() => _tab = kind),
            ),
          ),
          // 图标库很长，选项放在它前面。其他来源紧跟在候选或文字下面。
          if (shown == _Kind.icon) ?shapePicker,
          switch (shown) {
            _Kind.automatic => _autoPanel(context),
            _Kind.icon => _iconPanel(context),
            _Kind.emoji => _emojiPanel(context),
            _Kind.text || _Kind.image => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(spacing: 12, children: [_textPanel(context), _imagePanel(context)]),
            ),
          },
          if (shown != _Kind.icon) ?shapePicker,
          if (letters)
            LetterBackground(
              automatic: folderColor(_project.path),
              value: _letterColor,
              onChanged: (value) => setState(() => _letterColor = value),
            ),
          if (!_device &&
              _computer.projectSetup &&
              shown == _Kind.text &&
              _kind == _Kind.image &&
              _photo?.transparent == true)
            ImageBackground(value: _background, onChanged: (value) => setState(() => _background = value)),
          if (!_device && !_rich)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Text(strings.avatarOutdated, style: context.sizes.meta(colors.textSecondary)),
            ),
        ],
      ),
    );
  }

  Widget _autoPanel(BuildContext context) {
    final strings = Strings.of(context);
    final name = _name.text.trim().isEmpty ? _project.name : _name.text.trim();
    final initials = Project(
      id: _project.id,
      path: _project.path,
      name: name,
      deviceId: _project.deviceId,
      avatarShape: _shape,
      letterColor: _letterColor,
    );
    final current = _kind == _Kind.automatic ? _candidate : null;
    void choose(String source) => setState(() {
      _text.clear();
      _dropPhoto();
      _kind = _Kind.automatic;
      _source = source;
    });
    return FutureBuilder(
      future: ObjectIcons.groups(context, computer: false),
      builder: (context, groups) {
        final labels = {
          for (final group in groups.data ?? const <ObjectGroup>[])
            for (final item in group.items) item.name: item.label,
        };
        String label(ProjectAvatarCandidate option) => labels[option.icon?.name] ?? option.source;
        final note = switch (_kind) {
          _Kind.emoji => strings.avatarLegacy,
          _ when _previewFailed => strings.avatarNoPreview,
          _ when _options == null && _computer.projectSetup => strings.avatarLoading,
          _Kind.automatic when _source == 'initials' => strings.avatarLetters,
          _Kind.automatic when _source != 'auto' && current == null => strings.avatarMissing,
          _ when current != null =>
            '${_source == 'auto' ? strings.avatarFollow : strings.avatarPinned} · ${label(current)}',
          _ => strings.avatarAutoHint,
        };
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            children: [
              _grid([
                for (final option in _options ?? const <ProjectAvatarCandidate>[])
                  if (option.image != null || option.icon != null)
                    _Choice(
                      label: label(option),
                      selected: current == option,
                      onTap: () => choose(option.source),
                      child: option.image == null
                          ? ObjectImage(option.icon!.name, size: 30)
                          : ClipRRect(
                              borderRadius: productRadius(30),
                              child: Image.memory(base64Decode(option.image!.data), width: 30, height: 30),
                            ),
                    ),
                _Choice(
                  label: strings.avatarLetters,
                  selected:
                      _kind == _Kind.automatic &&
                      (_source == 'initials' || _options != null && current == null || !_computer.projectSetup),
                  onTap: () => choose('initials'),
                  child: ProjectFace(initials, size: 30),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.sizes.meta(context.colors.textSecondary),
                      ),
                    ),
                    if (_kind != _Kind.automatic || _source != 'auto')
                      TextButton(onPressed: () => choose('auto'), child: Text(strings.avatarFollow)),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 每个的点击范围不小于 44，宽了多放几列。
  static Widget _grid(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth ~/ 44).clamp(1, 12);
        return Column(
          children: [
            for (var i = 0; i < children.length; i += columns)
              Row(
                children: [
                  for (var j = i; j < i + columns; j++)
                    Expanded(child: j < children.length ? children[j] : const SizedBox()),
                ],
              ),
          ],
        );
      },
    ),
  );

  Widget _iconPanel(BuildContext context) => FutureBuilder(
    future: ObjectIcons.groups(context, computer: _device),
    builder: (context, groups) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (:label, :items) in groups.data ?? const <ObjectGroup>[]) ...[
          if (label.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
              child: Semantics(
                header: true,
                child: Text(label, style: context.sizes.meta(context.colors.textSecondary, weight: FontWeight.w600)),
              ),
            ),
          _grid([
            if (_device)
              _Choice(
                label: Strings.of(context).computerDefaultIcon,
                selected: _icon == null,
                onTap: () => setState(() => _icon = null),
                child: LineIcon(LineIcons.arrowClockwise, size: context.sizes.iconToolbar),
              ),
            for (final (:name, :label) in items)
              _Choice(
                label: label,
                selected: _kind == _Kind.icon && _icon == name,
                onTap: () => setState(() {
                  _text.clear();
                  _dropPhoto();
                  _kind = _Kind.icon;
                  _icon = name;
                }),
                child: ObjectImage(name, size: 28),
              ),
          ]),
          const SizedBox(height: 8),
        ],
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
              if (_kind != _Kind.text) {
                setState(() {
                  _kind = _Kind.text;
                  _dropPhoto();
                });
              }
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
    final photo = _kind == _Kind.image ? _photo : null;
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
                      LineIcon(LineIcons.image, size: 24, color: colors.textSecondary),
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
                AvatarCropArea(
                  photo.image,
                  photo.crop,
                  background: photo.transparent ? imageFill(_background) : null,
                  onChanged: _crop,
                  onDone: _encode,
                ),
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
                          min: minCropZoom(photo.image, transparent: photo.transparent),
                          max: maxZoom,
                          value: photo.crop.zoom,
                          onChanged: (zoom) => _crop((center: photo.crop.center, zoom: zoom)),
                          onChangeEnd: (_) => _encode(),
                          semanticFormatterCallback: (value) => '${strings.zoom} ${value.toStringAsFixed(1)}×',
                        ),
                      ),
                      Text(strings.cropHint, style: note),
                      if (photo.changed && _encoded == null && _imageFailure == null)
                        Text(strings.compressing, style: note),
                      Wrap(
                        spacing: 4,
                        children: [
                          TextButton(
                            onPressed: _pickImage,
                            style: TextButton.styleFrom(
                              backgroundColor: colors.field,
                              foregroundColor: colors.textPrimary,
                            ),
                            child: Text(strings.changePhoto),
                          ),
                          TextButton(onPressed: () => _reset(initials: true), child: Text(strings.remove)),
                        ],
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
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors['surface.sunken'],
    borderRadius: TenonRadius.lg,
    clipBehavior: Clip.antiAlias,
    child: child,
  );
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
      style: context.sizes.input(context.sizes.ui(colors.textPrimary)),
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
        child: Tooltip(
          message: label,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(height: 44, child: Center(child: child)),
          ),
        ),
      ),
    );
  }
}

/// 拖动选取范围，双指缩放。圆里是成品，圆外压暗，能看到会裁掉什么。
class AvatarCropArea extends StatefulWidget {
  const AvatarCropArea(
    this.image,
    this.crop, {
    super.key,
    this.background,
    required this.onChanged,
    required this.onDone,
  });

  final ui.Image image;
  final Crop crop;
  final Color? background;
  final ValueChanged<Crop> onChanged;
  final VoidCallback onDone;

  @override
  State<AvatarCropArea> createState() => AvatarCropAreaState();
}

class AvatarCropAreaState extends State<AvatarCropArea> {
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
      child: CustomPaint(size: _size, painter: _CropPainter(widget.image, widget.crop, widget.background)),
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
  const _CropPainter(this.image, this.crop, this.background);

  final ui.Image image;
  final Crop crop;
  final Color? background;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.center(Offset.zero);
    canvas.clipRect(Offset.zero & size);
    if (background == Colors.transparent) {
      const Checkerboard().paint(canvas, size);
    } else {
      canvas.drawColor(background ?? Colors.black, BlendMode.src);
    }
    drawAvatarCrop(canvas, image, crop, size);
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
  bool shouldRepaint(_CropPainter old) => old.image != image || old.crop != crop || old.background != background;
}

class _FacePainter extends CustomPainter {
  const _FacePainter(this.image, this.crop);

  final ui.Image image;
  final Crop crop;

  @override
  void paint(Canvas canvas, Size size) => drawAvatarCrop(canvas, image, crop, size);

  @override
  bool shouldRepaint(_FacePainter old) => old.image != image || old.crop != crop;
}
