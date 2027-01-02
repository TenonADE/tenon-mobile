import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:tenon_protocol/tenon_protocol.dart';

import 'harness_mark.dart';
import 'line_icon.dart';
import 'place_icon.dart';
import 'theme.dart';
import 'tokens.gen.dart';

/// 头像的背景色名，按项目文件夹名分配，各端的算法相同，见 `../design/SPEC.md` 的“项目头像”。
String faceColor(Project project) => (project.letterColor ?? folderColor(project.path)).value;

ProjectLetterColor folderColor(String path) {
  final folder = path.split(RegExp(r'[/\\]')).lastWhere((part) => part.isNotEmpty, orElse: () => '');
  // 32 位 FNV-1a，取最高 3 位。
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(folder)) {
    hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
  }
  return ProjectLetterColor.values[hash >> 29];
}

Color imageFill(ProjectImageBackground? background) => switch (background) {
  ProjectImageBackground.light => AvatarImageTokens.light,
  ProjectImageBackground.dark => AvatarImageTokens.dark,
  null => Colors.transparent,
};

LinearGradient letterGradient(String color) =>
    LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: avatarGradients[color]!);

/// 名称最后一段的前两个英文字母或数字，中文名取第一个字。
String faceLetters(String name) {
  final part = name.split(RegExp(r'[-_.\s]+')).where((part) => part.isNotEmpty).lastOrNull;
  if (part == null) return name.characters.take(2).toString();
  final ascii = RegExp(r'^[a-zA-Z0-9]{1,2}').firstMatch(part)?[0];
  return ascii == null ? part.characters.first : ascii[0].toUpperCase() + ascii.substring(1).toLowerCase();
}

/// 从正方形四角各切去边长的 1 / (2 + √2)，使斜边和水平边等长。
List<Offset> octagonPoints(Rect rect) {
  final cut = rect.width / (2 + math.sqrt2);
  return [
    Offset(rect.left + cut, rect.top),
    Offset(rect.right - cut, rect.top),
    Offset(rect.right, rect.top + cut),
    Offset(rect.right, rect.bottom - cut),
    Offset(rect.right - cut, rect.bottom),
    Offset(rect.left + cut, rect.bottom),
    Offset(rect.left, rect.bottom - cut),
    Offset(rect.left, rect.top + cut),
  ];
}

class _FaceBackground extends CustomPainter {
  const _FaceBackground(this.shape, {this.gradient, this.color, this.outline = BorderSide.none});

  final ProjectAvatarShape shape;
  final Gradient? gradient;
  final Color? color;
  final BorderSide outline;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final rect = box.deflate(outline.width / 2);
    final path = switch (shape) {
      ProjectAvatarShape.circle => Path()..addOval(rect),
      ProjectAvatarShape.roundedSquare =>
        Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(rect.width * 0.205))),
      ProjectAvatarShape.octagon => Path()..addPolygon(octagonPoints(rect), true),
    };
    final fill = Paint();
    if (gradient != null) {
      fill.shader = gradient!.createShader(box);
    } else {
      fill.color = color!;
    }
    canvas.drawPath(path, fill);
    if (outline.style != BorderStyle.none) canvas.drawPath(path, outline.toPaint());
  }

  @override
  bool shouldRepaint(_FaceBackground old) =>
      shape != old.shape || gradient != old.gradient || color != old.color || outline != old.outline;
}

/// 项目的头像，用在两行的列表和任务页顶栏。[project] 为 null 是“无项目”。
class ProjectFace extends StatelessWidget {
  const ProjectFace(
    this.project, {
    required this.size,
    super.key,
    this.image,
    this.harness,
    this.dimHarness = false,
    this.tagged = false,
    this.shape,
    this.noBackground,
  });

  final Project? project;
  final double size;

  /// 形状选择器预览指定的形状，单行项目图标固定为圆形。
  final ProjectAvatarShape? shape;

  /// 形状选择器预览是否无背景，仅用于内置图标和技术栈图标。
  final bool? noBackground;

  /// 上传的图片。没读到时为 null，显示字母。
  final Uint8List? image;

  /// 为 true 时在右下角嵌 [harness] 的图标。
  final bool tagged;
  final String? harness;
  final bool dimHarness;

  @override
  Widget build(BuildContext context) {
    final project = this.project;
    final color = project == null ? 'slate' : faceColor(project);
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
    final backgroundShape = project == null || project.avatar is AvatarImage
        ? ProjectAvatarShape.circle
        : shape ?? project.avatarShape ?? ProjectAvatarShape.circle;
    final bare = noBackground ?? project?.avatarNoBackground == true;
    Widget gradient(Widget child) => CustomPaint(
      painter: _FaceBackground(backgroundShape, gradient: letterGradient(color)),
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
        // 自动识别的产品图标保留原图轮廓与透明边，不额外裁圆角。
        final image when project.avatarSource != null => Image.memory(
          image,
          fit: BoxFit.contain,
          cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => fallback,
        ),
        final image => ClipRRect(
          borderRadius: TenonRadius.full,
          child: ColoredBox(
            color: imageFill(project.imageBackground),
            child: Image.memory(
              image,
              fit: BoxFit.cover,
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => fallback,
            ),
          ),
        ),
      },
      (null, final EmojiIcon icon) => plain(
        context.colors['avatar.${folderColor(project.path).value}.tint'],
        PlaceIcon(icon, fallback: 'folder', size: size * 0.5, glyph: size * 0.5),
      ),
      (null, BuiltinIcon(:final name)) =>
        bare
            ? Center(
                child: ObjectImage(name, size: size * 0.88, orElse: fallback),
              )
            : ObjectImage(
                name,
                size: size * (tagged && name == 'stack-typescript' ? 0.595 : 0.62),
                frame: (image) => CustomPaint(
                  painter: _FaceBackground(
                    backgroundShape,
                    color: context.colors.field,
                    outline: context.colors.avatarOutline,
                  ),
                  child: Center(
                    child: tagged && name == 'stack-typescript'
                        ? Transform.translate(offset: Offset(-size * 0.03, -size * 0.03), child: image)
                        : image,
                  ),
                ),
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
                  child: Center(
                    child: HarnessMark(harness, size: tag * 0.76, dim: dimHarness),
                  ),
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

/// 固定来源找不到时暂用首字母，跟随推荐没有候选时仍用文件夹。
bool showProjectInitials(Project project) =>
    project.avatarSource != null && project.avatarSource != 'auto' && project.avatar == null && project.icon == null;

/// 单行列表中，图片、文字和固定首字母共用头像，其他图标直接显示。
class ProjectIcon extends StatelessWidget {
  const ProjectIcon(this.project, {required this.image, required this.open, super.key});

  final Project? project;
  final Uint8List? image;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final size = context.sizes.icon;
    final project = this.project;
    if (project != null && showProjectInitials(project) ||
        project?.avatar is TextAvatar ||
        image != null && project?.avatar is AvatarImage) {
      final glyph = context.sizes.glyph;
      return SizedBox.square(
        dimension: size,
        child: OverflowBox(
          minWidth: glyph,
          maxWidth: glyph,
          minHeight: glyph,
          maxHeight: glyph,
          child: ProjectFace(project, size: glyph, image: image, shape: ProjectAvatarShape.circle),
        ),
      );
    }
    return PlaceIcon(project?.icon, fallback: open ? 'folder-open' : 'folder', size: size);
  }
}
