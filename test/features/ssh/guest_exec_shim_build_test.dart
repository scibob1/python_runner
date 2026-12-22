import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/debian_shell_support.dart';
import 'package:python_runner/features/ssh/application/terminal/guest_exec_shim_build.dart';

void main() {
  test('the script compiles to a temporary file before installing it', () {
    final script = shimBuildScript(source: '/s.c', library: '/l.so');
    expect(script, contains('-o /l.so.new /s.c -ldl && mv -f /l.so.new /l.so'));
    expect(script, contains('command -v gcc'));
    expect(script, contains('-lt $kShimBuildAttempts'));
  });

  test('a script replaces the interactive shell arguments', () {
    final launch = DebianShellLaunch.fromMap(<String, Object?>{
      'command': ['proot', '/usr/bin/env', '-i', '/bin/bash', '--norc', '-i'],
      'shell': '/bin/bash',
    });
    expect(
      launch.scriptCommand('true'),
      ['proot', '/usr/bin/env', '-i', '/bin/bash', '-c', 'true'],
    );
  });
}
