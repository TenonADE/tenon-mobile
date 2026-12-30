import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'harness_mark.dart';
import 'line_icon.dart';
import 'place_icon.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 头像的背景色名，按项目文件夹名分配，各端的算法相同，见 `../design/SPEC.md` 的“项目头像”。
String faceColor(Project project) {
  final folder = project.path.split(RegExp(r'[/\\]')).lastWhere((part) => part.isNotEmpty, orElse: () => '');
  // 32 位 FNV-1a，取最高 3 位。
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(folder)) {
    hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
  }
  return const ['blue', 'indigo', 'pink', 'violet', 'teal', 'green', 'olive', 'slate'][hash >> 29];
}

/// 没改过头像时显示的字：名称最后一段的前两个字母，中文名取第一个字。
String faceLetters(String name) {
  final part = name.split(RegExp('[-_ .]')).lastWhere((part) => part.isNotEmpty, orElse: () => name);
  final letters = part.characters.take(part.startsWith(RegExp(r'[\u0000-\u02ff]')) ? 2 : 1).toString();
  return letters.isEmpty ? letters : letters[0].toUpperCase() + letters.substring(1);
}

/// 项目的圆形头像，用在两行的列表和任务页顶栏，旁边一定另有项目名。[project] 为 null 是“无项目”。
class ProjectFace extends StatelessWidget {
  const ProjectFace(this.project, {required this.size, super.key, this.image, this.harness, this.tagged = false});

  final Project? project;
  final double size;

  /// 上传的图片。没读到时为 null，显示字母。
  final Uint8List? image;

  /// 为 true 时在右下角嵌 [harness] 的图标。
  final bool tagged;
  final String? harness;

  @override
  Widget build(BuildContext context) {
    final project = this.project;
    final color = project == null ? 'slate' : faceColor(project);
    final [top, bottom] = avatarGradients[color]!;
    Widget letters(String text) => Text(
      text,
      textScaler: TextScaler.noScaling,
      style: TextStyle(
        fontSize: size * 0.38 * (text.length > 1 && text.startsWith(RegExp(r'[^\u0000-\u02ff]')) ? 0.86 : 1),
        height: 1,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
    );
    Widget plain(Color color, Widget child) => DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      child: Center(child: child),
    );
    Widget gradient(Widget child) => DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [top, bottom]),
      ),
      child: Center(child: child),
    );
    final fallback = gradient(letters(faceLetters(project?.name ?? '')));
    final face = switch ((project?.avatar, project?.icon)) {
      _ when project == null => gradient(
        LineIcon(LineIcons.chatCircle, size: size * 0.5, color: Colors.white, selected: true),
      ),
      (TextAvatar(:final text), _) => gradient(letters(text)),
      (AvatarImage(), _) => switch (image) {
        null => fallback,
        final image => _Picture(image, size: size, fallback: fallback),
      },
      (null, final EmojiIcon icon) => plain(
        context.colors['avatar.$color.tint'],
        PlaceIcon(icon, fallback: 'folder', size: size * 0.5, glyph: size * 0.5),
      ),
      (null, BuiltinIcon(:final name)) => ObjectImage(
        name,
        size: size * 0.62,
        frame: (image) => plain(context.colors.field, image),
        orElse: fallback,
      ),
      (null, null) => fallback,
    };
    final tag = size * 0.44;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            if (tagged) ...[
              ClipPath(clipper: CornerCut(Offset(size + 3 - tag / 2, size + 2 - tag / 2), tag / 2), child: face),
              Positioned(
                right: -3,
                bottom: -2,
                child: SizedBox.square(
                  dimension: tag,
                  child: Center(child: HarnessMark(harness, size: tag * 0.76)),
                ),
              ),
            ] else
              face,
          ],
        ),
      ),
    );
  }
}

/// 在头像上挖掉一个圆，透出下面的背景，和角上的图标或圆点隔开。
class CornerCut extends CustomClipper<Path> {
  const CornerCut(this.center, this.radius);

  final Offset center;
  final double radius;

  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect((Offset.zero & size).inflate(size.width))
    ..addOval(Rect.fromCircle(center: center, radius: radius));

  @override
  bool shouldReclip(CornerCut old) => old.center != center || old.radius != radius;
}

/// 单行列表里的项目图标：表情、彩色图标和图片直接显示，其他的是文件夹，[open] 时是打开的。
class ProjectIcon extends StatelessWidget {
  const ProjectIcon(this.project, {required this.image, required this.open, super.key});

  final Project? project;
  final Uint8List? image;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final size = context.sizes.icon;
    if (project?.avatarSource == 'initials') {
      return SizedBox.square(
        dimension: size,
        child: Center(child: ProjectFace(project, size: context.sizes.glyph)),
      );
    }
    PlaceIcon icon(DisplayIcon? icon) => PlaceIcon(icon, fallback: open ? 'folder-open' : 'folder', size: size);
    return switch (project?.avatar) {
      AvatarImage() => switch (image) {
        null => icon(null),
        final image => _Picture(image, size: context.sizes.glyph, fallback: icon(null)),
      },
      TextAvatar() => icon(null),
      null => icon(project?.icon),
    };
  }
}

class _Picture extends StatelessWidget {
  const _Picture(this.image, {required this.size, required this.fallback});

  final Uint8List image;
  final double size;
  final Widget fallback;

  @override
  Widget build(BuildContext context) => ClipOval(
    child: Image.memory(
      image,
      width: size,
      height: size,
      fit: BoxFit.cover,
      cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => fallback,
    ),
  );
}
