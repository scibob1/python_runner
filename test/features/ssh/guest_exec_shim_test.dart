import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/debian_shell_support.dart';
import 'package:python_runner/features/ssh/application/terminal/guest_exec_shim.dart';
import 'package:python_runner/features/ssh/application/terminal/guest_exec_shim_source.dart';

DebianShellLaunch _launch(List<String> command, {String shell = '/bin/bash'}) =>
    DebianShellLaunch.fromMap(<String, Object?>{
      'command': command,
      'environment': <String, String>{},
      'tempDir': '',
      'shell': shell,
      'compatMode': 'true',
    });

void main() {
  test('the build command compiles the written source into the preloaded file', () {
    expect(GuestExecShim.compileCommand, contains(GuestExecShim.guestSourcePath));
    expect(GuestExecShim.compileCommand, contains(GuestExecShim.guestLibraryPath));
    expect(GuestExecShim.preloadEntry, 'LD_PRELOAD=/usr/local/lib/pyrunner-exec.so');
  });

  test('the source covers the exec functions programs use', () {
    for (final name in [
      'int execve(',
      'int execv(',
      'int execvp(',
      'int execvpe(',
      'int execl(',
      'int execlp(',
      'int execle(',
      'int posix_spawn(',
      'int posix_spawnp(',
    ]) {
      expect(guestExecShimSource, contains(name));
    }
  });

  test('entries go in front of the shell program, after the env arguments', () {
    final launch = _launch([
      'proot',
      '-w',
      '/root',
      '/usr/bin/env',
      '-i',
      'PS1=x',
      '/bin/bash',
      '--norc',
      '-i',
    ]).withGuestEnvironment(const [GuestExecShim.preloadEntry]);
    expect(launch.command, [
      'proot',
      '-w',
      '/root',
      '/usr/bin/env',
      '-i',
      'PS1=x',
      'LD_PRELOAD=/usr/local/lib/pyrunner-exec.so',
      '/bin/bash',
      '--norc',
      '-i',
    ]);
  });

  test('a launch without the shell in its command is left alone', () {
    final launch = _launch(['proot', '-w', '/root']);
    expect(
      launch.withGuestEnvironment(const ['A=1']).command,
      ['proot', '-w', '/root'],
    );
  });

  test('no entries change nothing', () {
    final launch = _launch(['proot', '/bin/bash']);
    expect(launch.withGuestEnvironment(const []).command, ['proot', '/bin/bash']);
  });
}
