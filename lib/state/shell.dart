/// 命令在界面上的写法。只认得出时才改写，认不出就原样返回。
library;

final _shell = RegExp(r'^\s*(?:[\w./~-]*/)?(?:zsh|bash|sh)\s+(?:-[li]+\s+)*-[li]*c\s+');

/// 去掉 `/bin/zsh -lc '…'` 这层外壳，得到里面的完整命令。
String unwrapShell(String command) {
  final shell = _shell.firstMatch(command);
  if (shell == null) return command;
  final source = command.substring(shell.end).trimRight();
  final inner = StringBuffer();
  var at = 0;
  while (at < source.length) {
    final char = source[at];
    if (char == "'") {
      final end = source.indexOf("'", at + 1);
      if (end < 0) return command;
      inner.write(source.substring(at + 1, end));
      at = end + 1;
    } else if (char == '"') {
      final text = RegExp(r'"((?:[^"\\$`]|\\[\s\S])*)"').matchAsPrefix(source, at);
      // 引号里有外层 shell 要展开的内容，实际执行的不是字面上这些。
      if (text == null) return command;
      inner.write(
        text[1]!.replaceAllMapped(RegExp(r'\\([\s\S])'), (match) {
          final next = match[1]!;
          return next == '\n'
              ? ''
              : r'"\$`'.contains(next)
              ? next
              : match[0]!;
        }),
      );
      at = text.end;
    } else {
      final plain = RegExp(r'(?:[\w./:=@%+,-]|\\[^\n])+').matchAsPrefix(source, at);
      // 引号外还有别的参数、管道或展开。
      if (plain == null) return command;
      inner.write(plain[0]!.replaceAllMapped(RegExp(r'\\(.)'), (match) => match[1]!));
      at = plain.end;
    }
  }
  return inner.isEmpty ? command : '$inner';
}

final _setup = RegExp(r'(?:set|export|cd)(?![^\s;&|])');
final _assignment = RegExp(r'[A-Za-z_]\w*\+?=');
final _blank = RegExp(r'(?:[\s;]|#.*)*');
final _space = RegExp(r'[ \t]*');

/// 第一条真正执行的命令所在的那一行，跳过前面的 `set`、`export`、`cd`、变量赋值和注释。只有这些时显示原来的第一行。
///
/// 规则和桌面的 `src/renderer/lib/shell.ts` 一致。
String commandTitle(String command) {
  String line(String text) => text.trim().split('\n').first;
  var at = 0;
  while (true) {
    at = _blank.matchAsPrefix(command, at)!.end;
    int? end = at;
    if (_setup.matchAsPrefix(command, at) != null) {
      end = _until(command, at, '\n;&|');
    } else {
      while (end != null && _assignment.matchAsPrefix(command, end) != null) {
        end = _until(command, end, ' \t\n;&|');
        if (end != null) end = _space.matchAsPrefix(command, end)!.end;
      }
    }
    if (end == null || end == command.length) return line(command);
    final and = command.startsWith('&&', end);
    // 后面还有词的赋值是命令的一部分，接管道、`||` 或放到后台的也不算准备语句。
    if (end == at || !and && !'\n;#'.contains(command[end])) return line(command.substring(at));
    at = and ? end + 2 : end;
  }
}

/// 从 [start] 走到第一个 [stops] 里的字符，引号、括号和注释各算一个整体。解析不了时返回 null。
int? _until(String text, int start, String stops) {
  int? at = start;
  while (at != null && at < text.length && !stops.contains(text[at])) {
    at = _skip(text, at);
  }
  return at;
}

int? _skip(String text, int at) {
  final next = at + 1 < text.length ? text[at + 1] : '';
  switch (text[at]) {
    case r'\':
      return next.isEmpty ? null : at + 2;
    // 反引号、$'…' 和 here-doc 的规则不同，不解析。
    case '`':
    case r'$' when next == "'":
    case '<' when next == '<':
      return null;
    case "'":
      final end = text.indexOf("'", at + 1);
      return end < 0 ? null : end + 1;
    case '#' when at == 0 || ' \t\n'.contains(text[at - 1]):
      final end = text.indexOf('\n', at);
      return end < 0 ? text.length : end;
    case '"':
      return _close(text, at + 1, '"');
    case '(':
      return _close(text, at + 1, ')');
    case r'$' when next == '(':
      return _close(text, at + 2, ')');
    case r'$' when next == '{':
      return _close(text, at + 2, '}');
    default:
      return at + 1;
  }
}

int? _close(String text, int start, String close) {
  int? at = start;
  while (at != null && at < text.length) {
    if (text[at] == close) return at + 1;
    // 双引号里只有转义和展开有特殊含义。
    at = close != '"' || r'\$`'.contains(text[at]) ? _skip(text, at) : at + 1;
  }
  return null;
}
