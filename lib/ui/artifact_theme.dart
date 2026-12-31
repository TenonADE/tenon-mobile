import 'dart:convert';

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
    'chart-1': colors.link,
    'chart-2': colors.tool,
    'chart-3': colors.background,
    'chart-4': colors.waitingDot,
    'chart-5': colors.error,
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
