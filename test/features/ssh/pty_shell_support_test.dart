import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/pty_shell_support.dart';

void main() {
  test('the shell keeps its own line editor on a PTY', () {
    expect(
      ptyShellArguments(['/bin/bash', '--norc', '--noediting', '-i']),
      ['/bin/bash', '--norc', '-i'],
    );
  });

  test('arguments without the pipe-mode flag are unchanged', () {
    expect(ptyShellArguments(['/bin/sh', '-i']), ['/bin/sh', '-i']);
    expect(ptyShellArguments(const []), isEmpty);
  });

  test('exit descriptions', () {
    expect(ptyExitDescription(code: 0), 'code 0');
    expect(ptyExitDescription(signal: 9), 'signal 9');
    expect(ptyExitDescription(), 'unknown');
  });
}
