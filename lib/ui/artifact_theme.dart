import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

import '../state/artifact_files.dart';
import 'theme.dart';
import 'tokens.gen.dart';

String artifactVariables(TenonColors colors, Brightness brightness) {
  final palette = {
    'bg': colors.app,
    'card': colors.raised,
    'text': colors.textBody,
    'muted': colors.textSecondary,
    'border': colors['border.strong'],
    'accent': colors.accent,
    'on-accent': colors.accentText,
    'link': colors.link,
    'success': colors.success,
    'warning': colors.waiting,
    'error': colors.error,
    for (final (i, color) in colors.chartColors.indexed) 'chart-${i + 1}': color,
  };
  String css(Color color) =>
      'rgba(${(color.r * 255).round()},${(color.g * 255).round()},${(color.b * 255).round()},${color.a})';
  return [
    '@layer tenon { :root { color-scheme: ${brightness.name};',
    for (final e in palette.entries) '--tenon-${e.key}: ${css(e.value)};',
    '--tenon-radius: ${RadiusTokens.radiusMd}px;',
    '--tenon-font: -apple-system,BlinkMacSystemFont,"SF Pro Text","Segoe UI","PingFang SC","Microsoft YaHei",sans-serif;',
    '--tenon-mono: "SF Mono","JetBrains Mono",Menlo,Consolas,"PingFang SC",monospace;',
    '} }',
  ].join('\n');
}

// 只匹配文档开头，不能把样式写到脚本、注释或正文字符串里的 <head>。
final _prefix = RegExp(
  r'^(?:\s|<!--[\s\S]*?-->)*(?:<!doctype\s+html[^>]*>\s*)?(?:<html(?:\s[^>]*)?>\s*)?(?:<head(?:\s[^>]*)?>)?',
  caseSensitive: false,
);

Future<ArtifactFile> themedArtifact(ArtifactFile file, String? variables) async {
  if (variables == null || file.mimeType.split(';').first.trim().toLowerCase() != 'text/html') return file;
  final css = await rootBundle.loadString('assets/artifact.gen.css');
  final html = utf8.decode(file.bytes);
  final offset = _prefix.firstMatch(html)!.end;
  final result = html.replaceRange(offset, offset, '<style>$variables\n$css</style>');
  return (bytes: utf8.encode(result), mimeType: file.mimeType);
}

/// 桌面视图按这个宽度排版，窗口本来就有这么宽时不需要。
const desktopWidth = 1024.0;

/// 桌面视图在 [window] 这么宽的窗口里放下整页的倍数。
double _wholePage(double window) => min(1.0, (window / desktopWidth * 1000).floor() / 1000);

/// 双指最小能缩到几倍。[loaded] 是写进桌面视口的窗口宽度，普通视图为 null，[window] 是现在的宽度。
/// 网页有横向溢出时，普通视图也能缩到放下 [content] 这么宽。
double lowestScale(double? loaded, {required double window, required double content}) =>
    loaded == null ? min(1.0, window / max(content, 1)) : max(_wholePage(loaded), _wholePage(window));

// 跳过注释、脚本这类原文和属性里的字符串，只看真正的标签。
final _tags = RegExp(
  r'<!--(?:-?>|[\s\S]*?(?:--!?>|$))'
  r'|<(script|style|textarea|title|template|noscript|iframe|xmp)\b[\s\S]*?(?:</\1\s*>|$)'
  r"""|<[a-z/](?:"[^"]*"|'[^']*'|[^'">])*>""",
  caseSensitive: false,
);
final _attribute = RegExp(r"""([^\s"'<>/=]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))""");

/// 改写网页自带的视口。[window] 为窗口宽度时换成桌面视图，否则只去掉禁止缩放的设置。
String viewportHtml(String html, {double? window}) {
  final result = html.replaceAllMapped(_tags, (match) {
    final tag = match[0]!;
    if (!tag.startsWith(RegExp(r'<meta[\s/]', caseSensitive: false))) return tag;
    final attributes = {for (final a in _attribute.allMatches(tag)) a[1]!.toLowerCase(): a[2] ?? a[3] ?? a[4] ?? ''};
    if (attributes['name']?.trim().toLowerCase() != 'viewport') return tag;
    if (window != null) return '';
    final content = attributes['content'] ?? '';
    final kept = content
        .split(RegExp('[,;]'))
        .where((part) => !RegExp(r'^\s*(user-scalable|maximum-scale)\s*=', caseSensitive: false).hasMatch(part))
        .join(',');
    return kept.length == content.length ? tag : '<meta name="viewport" content="${kept.replaceAll('"', '')}">';
  });
  if (window == null) return result;
  // 手机停在看得清字的大小，左右滑着看。竖屏平板差得不多，直接放下整页。
  final whole = _wholePage(window);
  final scale = whole >= 0.7 ? whole : 0.8;
  final offset = _prefix.firstMatch(result)!.end;
  return result.replaceRange(
    offset,
    offset,
    '<meta name="viewport" content="width=${desktopWidth.round()},initial-scale=$scale,'
    'minimum-scale=$whole,maximum-scale=5,user-scalable=yes">',
  );
}

/// 只改送进 WebView 的内容，存档文件不变。
ArtifactFile viewportFile(ArtifactFile file, {double? window}) {
  if (file.mimeType.split(';').first.trim().toLowerCase() != 'text/html') return file;
  // 逐字节对应，别的编码里的文字原样留着。开头的 BOM 会挡住对文档开头的判断。
  final bom = file.bytes.length >= 3 && file.bytes[0] == 0xef && file.bytes[1] == 0xbb && file.bytes[2] == 0xbf;
  final html = latin1.decode(bom ? file.bytes.sublist(3) : file.bytes);
  return (bytes: latin1.encode(viewportHtml(html, window: window)), mimeType: file.mimeType);
}
