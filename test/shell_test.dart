import 'package:flutter_test/flutter_test.dart';
import 'package:tenon_mobile/state/shell.dart';

void main() {
  test('去掉 shell 外壳，得到里面的完整命令', () {
    for (final (command, inner) in [
      ("/opt/homebrew/bin/zsh -lc 'git status'", 'git status'),
      ('bash -c "git log"', 'git log'),
      ('/bin/sh -l -c pwd', 'pwd'),
      ("zsh -lc 'set -e\nls | wc -l'", 'set -e\nls | wc -l'),
      // 命令里有单引号时的几种写法。
      ('''zsh -lc 'echo '"'"'好'"'"'' ''', "echo '好'"),
      ("zsh -lc 'echo '\\''好'\\'''", "echo '好'"),
      (r'''/bin/zsh -lc "rg 'a b' \"\$HOME\" \\n"''', r'''rg 'a b' "$HOME" \n'''),
    ]) {
      expect(unwrapShell(command), inner);
    }
  });

  test('解析不了的外壳原样保留', () {
    for (final command in [
      'git status',
      'zsh build.sh',
      "zsh -lc 'git status",
      "bash -c 'ls' | wc -l",
      "bash -c 'echo \$1' name",
      r'bash -c "echo $HOME"',
      "bash -ec 'false; ls'",
      "ssh host zsh -lc 'ls'",
    ]) {
      expect(unwrapShell(command), command);
    }
  });

  test('标题跳过准备语句，显示第一条真正执行的命令', () {
    for (final (command, title) in [
      (
        'set -e -o pipefail\nexport PATH="\$HOME/bin:\$PATH"\nV=\$HOME/a\nfor d in . desktop; do\n  ls\ndone',
        'for d in . desktop; do',
      ),
      ('export A=1 B="x; y" && flutter test', 'flutter test'),
      ("A='1' ; B=(a b); C=\$(cat x; echo \")\") # 说明 don't\nmake", 'make'),
      ("# 先看 it's\nset -eu\n\ngit diff", 'git diff'),
      // 赋值是这条命令的环境变量。
      ('X=1\nCI=1 pnpm test', 'CI=1 pnpm test'),
      ('settle now', 'settle now'),
      ('exported=1 run', 'exported=1 run'),
      ('cd a && make', 'make'),
      ('cd a; b', 'b'),
      ('set -e\ncd "/Users/me/a b" && cd c\npnpm test && cd ..', 'pnpm test && cd ..'),
      (r'cd "$(git rev-parse --show-toplevel)" && ls', 'ls'),
      ('cd a > /dev/null && make', 'make'),
      // 名字相近的命令不跳过。
      for (final command in ['cdk deploy && a', 'setup.sh && a', 'exports']) (command, command),
    ]) {
      expect(commandTitle(command), title);
    }
  });

  test('准备语句解析不了，或者没有别的命令时，显示原来的第一行', () {
    for (final (command, title) in [
      ("A='没有配对\nls", "A='没有配对"),
      ("A=\$(cat <<'EOF'\nit's\nEOF\n)\nls", "A=\$(cat <<'EOF'"),
      (r"A=$'it\'s'; ls", r"A=$'it\'s'; ls"),
      ('export A=1\nB=2', 'export A=1'),
      ('export -p | sort', 'export -p | sort'),
      for (final command in ['cd a', 'cd', 'cd a && cd b', 'cd a || exit 1', 'cd `pwd; x` && ls']) (command, command),
      ('set -e\ncd a || exit 1\nls', 'cd a || exit 1'),
      ('A=`date; pwd`\nls', 'A=`date; pwd`'),
      ('A=\$(date\nls', 'A=\$(date'),
    ]) {
      expect(commandTitle(command), title);
    }
  });
}
