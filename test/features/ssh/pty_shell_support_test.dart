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

  test('guest environment goes in front of the shell program', () {
    final args = ptyShellArguments(
      [
        'proot',
        '-w',
        '/root',
        '/usr/bin/env',
        '-i',
        'PS1=x',
        '/bin/bash',
        '--norc',
        '--noediting',
        '-i',
      ],
      shell: '/bin/bash',
      guestEnvironment: ['A=1', 'B=2'],
    );
    expect(args, [
      'proot',
      '-w',
      '/root',
      '/usr/bin/env',
      '-i',
      'PS1=x',
      'A=1',
      'B=2',
      '/bin/bash',
      '--norc',
      '-i',
    ]);
  });

  test('an unknown shell leaves the arguments alone', () {
    expect(
      ptyShellArguments(
        ['a', 'b'],
        shell: '/bin/zsh',
        guestEnvironment: ['A=1'],
      ),
      ['a', 'b'],
    );
  });

  test('bash is told to scroll long commands sideways', () {
    expect(ptyGuestEnvironment.single, contains('horizontal-scroll-mode on'));
  });

  test('mksh start-up file turns on emacs editing and Tab completion', () {
    expect(mkshInteractiveRc, contains('set -o emacs'));
    expect(mkshInteractiveRc, contains("bind '^I=complete'"));
  });

  test('exit descriptions', () {
    expect(ptyExitDescription(code: 0), 'code 0');
    expect(ptyExitDescription(signal: 9), 'signal 9');
    expect(ptyExitDescription(), 'unknown');
  });
}
