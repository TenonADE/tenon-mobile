import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'harness_mark.dart';
import 'place_icon.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 头像的背景色名。没指定或不认识时按项目文件夹名分配，各端的算法相同，见 `../design/SPEC.md` 的“项目头像”。
String faceColor(Project project) {
  if (avatarGradients.containsKey(project.color)) return project.color!;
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
  const ProjectFace(this.project, {required this.size, super.key, this.image, this.harness, this.behind});

  final Project? project;
  final double size;

  /// 上传的图片。没读到时为 null，显示字母。
  final Uint8List? image;

  /// Agent 名，和所在的底色 [behind] 一起给，在右下角嵌 Agent 图标。
  final String? harness;
  final Color? behind;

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
    Widget icon(IconData icon) => Icon(icon, size: size * 0.52, color: Colors.white);
    final fallback = letters(faceLetters(project?.name ?? ''));
    final emoji = project?.avatar == null ? project?.icon : null;
    final face = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: emoji is EmojiIcon ? context.colors['avatar.$color.tint'] : null,
        gradient: emoji is EmojiIcon
            ? null
            : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [top, bottom]),
      ),
      child: Center(
        child: switch (project?.avatar) {
          _ when project == null => icon(PhosphorIcons.folderFill),
          TextAvatar(:final text) => letters(text),
          AvatarImage() => switch (image) {
            null => fallback,
            final image => _Picture(image, size: size, fallback: fallback),
          },
          null => switch (project.icon) {
            EmojiIcon() => PlaceIcon(project.icon, fallback: PhosphorIcons.folder, size: size * 0.5),
            BuiltinIcon(:final name) => switch (PlaceIcon.named(name)) {
              (_, final fill) => icon(fill),
              null => fallback,
            },
            null => fallback,
          },
        },
      ),
    );
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            face,
            if (behind case final behind?)
              Positioned(
                right: -3,
                bottom: -2,
                child: Container(
                  width: size * 0.44,
                  height: size * 0.44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: behind, shape: BoxShape.circle),
                  child: HarnessMark(harness, size: size * 0.44 * 0.76),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 单行列表里的项目图标：表情、内置图标和图片直接显示，其他的是 [folder]。
class ProjectIcon extends StatelessWidget {
  const ProjectIcon(this.project, {required this.image, required this.folder, super.key});

  final Project? project;
  final Uint8List? image;
  final IconData folder;

  @override
  Widget build(BuildContext context) {
    final size = context.sizes.icon;
    final plain = Icon(folder, size: size, color: context.colors.textTertiary);
    return switch ((project?.avatar, project?.icon)) {
      (AvatarImage(), _) => switch (image) {
        null => plain,
        final image => _Picture(image, size: size + 2, fallback: plain),
      },
      (null, final EmojiIcon icon) => PlaceIcon(icon, fallback: folder, size: size),
      // 以前存在图标里的颜色不用。
      (null, BuiltinIcon(:final name)) => PlaceIcon(
        BuiltinIcon(name: name),
        fallback: folder,
        size: size,
      ),
      _ => plain,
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
