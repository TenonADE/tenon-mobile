import 'package:tenon_protocol/tenon_protocol.dart';

final _drive = RegExp(r'^[A-Za-z]:/');
final _task = RegExp(r'^(.*-tasks/[^/]+)/(.+)$');

bool _starts(String path, String prefix) =>
    _drive.hasMatch(path) ? path.toLowerCase().startsWith(prefix.toLowerCase()) : path.startsWith(prefix);

bool _relative(String path) =>
    path.isNotEmpty &&
    !path.startsWith('~') &&
    !path.contains(RegExp(r'[:\\\x00]')) &&
    !path.split('/').any((part) => part.isEmpty || part == '.' || part == '..');

String? _projectFile(String path, String root) {
  final dir = root.replaceAll(r'\', '/').replaceFirst(RegExp(r'/$'), '');
  final prefix = '$dir/';
  final file = path.replaceAll(r'\', '/');
  final relative = (_starts(file, prefix) ? file.substring(prefix.length) : file).replaceFirst(RegExp(r'^(\./)+'), '');
  return _relative(relative) ? relative : null;
}

/// 同桌面 file-refs。这里只判断能否显示入口，不把并排工作树的文件换成项目内的同名文件。
bool workspaceFile(String path, List<String> roots) {
  final file = path.replaceAll(r'\', '/');
  if (file.split('/').contains('..')) return false;
  final task = _task.firstMatch(file);
  for (final root in roots) {
    if (_projectFile(file, root) != null) return true;
    final dir = root.replaceAll(r'\', '/').replaceFirst(RegExp(r'/$'), '');
    if (task != null && (_starts(dir, '${task[1]}/') || _starts(file, '$dir-tasks/'))) {
      return _relative(task[2]!);
    }
  }
  return false;
}

final _suffix = RegExp(r'(?::(\d+)(?:[:-]\d+)?|#L(\d+)(?:-L?\d+)?)$');
final _host = RegExp(r'^(localhost|([\w-]+\.)+(com|org|net|io|dev|ai|app|cn|co))$', caseSensitive: false);
final _extensions =
    ('ts tsx mts cts js jsx mjs cjs vue svelte astro json jsonc json5 ndjson md mdx txt css scss sass less html htm xml svg yml yaml toml ini conf '
            'lock sh bash zsh fish ps1 py ipynb rb go rs java kt kts swift m mm c h cc cpp hpp cs php lua dart ex exs erl hs ml scala clj sql graphql gql proto '
            'prisma tf gradle plist csv tsv log diff patch png jpg jpeg gif webp avif ico pdf')
        .split(' ')
        .toSet();
const _names = {
  'Makefile',
  'Dockerfile',
  'Gemfile',
  'Rakefile',
  'Podfile',
  'Procfile',
  'LICENSE',
  'NOTICE',
  'CODEOWNERS',
};

/// 正文链接只认当前目录。行号支持 :12、:12:5、:12-20 和 #L12-L20。
PluginFileLink? linkedFile(String href, String root) {
  String text;
  try {
    text = Uri.decodeComponent(href.replaceFirst(RegExp(r'^file://(localhost)?(?=/)'), ''));
  } on FormatException {
    return null;
  }
  final suffix = _suffix.firstMatch(text);
  final path = text.substring(0, suffix?.start);
  if (path.contains(RegExp(r'[:?#]')) || _host.hasMatch(path.split('/').first)) return null;
  final relative = _projectFile(path, root);
  if (relative == null) return null;
  final name = relative.split('/').last;
  final ext = RegExp(r'.\.(\w+)$').firstMatch(name)?[1]?.toLowerCase();
  if (!_names.contains(name) && !_extensions.contains(ext)) return null;
  final line = suffix == null ? null : int.tryParse(suffix[1] ?? suffix[2]!);
  return PluginFileLink(path: relative, line: line != null && line > 0 ? line : null);
}

/// 网页只可申请相对路径，例外仅限 App 传入的那个预览目标。
bool fileAllowed(Map<String, Object?> payload, PluginFileLink? target) {
  final length = payload.length;
  final path = payload['path'];
  final id = payload['id'];
  final numbered = id is int && id > 0;
  return switch (payload['type']) {
    'list' => length == 2 && path is String && (path.isEmpty || _relative(path)),
    'collapse' => length == 2 && path is String && _relative(path),
    'open' || 'image' =>
      length == 3 &&
          numbered &&
          path is String &&
          (_relative(path) || payload['type'] == 'open' && path == target?.path),
    'find' => length == 4 && numbered && payload['all'] is bool && payload['query'] is String,
    _ => false,
  };
}

bool fileStateAllowed(Object? state, PluginFileLink? target) {
  if (state is! Map<String, Object?> ||
      state['expanded'] is! List ||
      state['treeTop'] is! num ||
      state['raw'] is! bool ||
      state['all'] is! bool ||
      !const {'tree', 'file'}.contains(state['view'])) {
    return false;
  }
  return state.entries.every((entry) {
        final value = entry.value;
        return switch (entry.key) {
          'expanded' => (value as List).every((path) => path is String && _relative(path)),
          'file' => value is String && (_relative(value) || value == target?.path),
          'query' => value is String,
          'line' => value is int && value > 0,
          'top' || 'resultTop' => value is num,
          'treeTop' || 'view' || 'raw' || 'all' => true,
          _ => false,
        };
      }) &&
      (state['view'] != 'file' || state['file'] != null);
}
