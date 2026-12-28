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

final _setup = RegExp(r'(?:set|export)(?![^\s;&|])');
final _assignment = RegExp(r'[A-Za-z_]\w*(?:\[[^\]]*\])?\+?=');
final _blank = RegExp(r'(?:[\s;]|#.*)*');
final _space = RegExp(r'(?:[ \t]|\\\n)*');

/// 第一条真正执行的命令所在的那一行，跳过前面的 `set`、`export`、变量赋值和注释。
String commandTitle(String command) {
  final original = command.trim().split('\n').first;
  var at = 0;
  while (true) {
    at = _blank.matchAsPrefix(command, at)!.end;
    if (at == command.length) return original;
    final start = at;
    final setup = _setup.matchAsPrefix(command, at) != null;
    while (true) {
      // 赋值后面还有命令时，赋值只是它的环境变量。
      final prepares = setup || _assignment.matchAsPrefix(command, at) != null;
      if (!prepares) return command.substring(start).split('\n').first.trimRight();
      final end = _wordEnd(command, at);
      if (end == null) return original;
      at = _space.matchAsPrefix(command, end)!.end;
      if (at == command.length) return original;
      if ('\n;#'.contains(command[at])) break;
      if (command.startsWith('&&', at)) {
        at += 2;
        break;
      }
      // 接了管道、重定向或 `||`，不是单纯的准备。
      if ('&|<>()'.contains(command[at])) return command.substring(start).split('\n').first.trimRight();
    }
  }
}

/// 一个词在哪里结束，引号没有配对时返回 null。
int? _wordEnd(String text, int start) {
  int? at = start;
  while (at != null && at < text.length) {
    final array = text[at] == '(' && at > start && text[at - 1] == '=';
    if (!array && ' \t\n;&|<>()'.contains(text[at])) break;
    at = _skip(text, at);
  }
  return at;
}

/// 跳过一个字符，或者一整段引号、括号和展开。
int? _skip(String text, int at) {
  final next = at + 1 < text.length ? text[at + 1] : '';
  switch (text[at]) {
    case r'\':
      return next.isEmpty ? null : at + 2;
    case "'":
      final end = text.indexOf("'", at + 1);
      return end < 0 ? null : end + 1;
    case '"' || '`':
      return _close(text, at + 1, text[at]);
    case '(':
      return _close(text, at + 1, ')');
    case r'$' when next == '(':
      return _close(text, at + 2, ')');
    case r'$' when next == '{':
      return _close(text, at + 2, '}');
    // $'…' 的转义规则不同，不解析。
    case r'$' when next == "'":
      return null;
    default:
      return at + 1;
  }
}

int? _close(String text, int start, String close) {
  int? at = start;
  while (at != null && at < text.length) {
    if (text[at] == close) return at + 1;
    // here-doc 的正文里引号不成对，不解析。
    if (text.startsWith('<<', at)) return null;
    // 双引号里的单引号和括号只是普通字符。
    at = close == '"' && "'(".contains(text[at]) ? at + 1 : _skip(text, at);
  }
  return null;
}
