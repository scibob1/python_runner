import 'dart:io';

import 'package:flutter_pty2/flutter_pty2.dart' show PtyEnvironment;
import 'package:path_provider/path_provider.dart';

import '../local_shell_prefs.dart';
import '../terminal_mode_prefs.dart';
import 'debian_shell_bridge.dart';
import 'pty_shell_support.dart';

/// What to run inside a PTY.
class PtyLaunch {
  const PtyLaunch({
    required this.executable,
    required this.environment,
    this.arguments = const <String>[],
    this.workingDirectory,
    this.notice = '',
    this.tempDir = '',
  });

  final String executable;
  final List<String> arguments;
  final PtyEnvironment environment;
  final String? workingDirectory;

  /// A line shown in grey when the shell starts.
  final String notice;

  /// proot's temporary directory, handed back when the shell ends.
  final String tempDir;
}

typedef PtyLauncher = Future<PtyLaunch> Function();

/// The Debian guest shell (proot) on a PTY, with the shell's own line editor.
Future<PtyLaunch> debianPtyLaunch(DebianShellBridge bridge) async {
  final launch = await bridge.prepare();
  final display = await TerminalModePrefs.loadDebianDisplay();
  return PtyLaunch(
    executable: launch.executable,
    arguments: ptyShellArguments(
      launch.arguments,
      shell: launch.shell,
      guestEnvironment: ptyGuestEnvironment(
        scroll: display == DebianPtyDisplay.scroll,
      ),
    ),
    environment: PtyEnvironment.replace(launch.environment),
    tempDir: launch.tempDir,
    notice: 'Debian (${launch.shell}) on a PTY',
  );
}

/// Android's own `/system/bin/sh` on a PTY, started where the local shell
/// starts.
Future<PtyLaunch> localPtyLaunch() async {
  final support = await getApplicationSupportDirectory();
  var dir = support.path;
  final custom = await LocalShellPrefs.loadStartDir();
  if (custom != null && Directory(custom).existsSync()) dir = custom;
  final shell = File('/system/bin/sh').existsSync() ? '/system/bin/sh' : 'sh';
  final display = await TerminalModePrefs.loadDebianDisplay();
  // Kept in the app's private directory, not in the start directory.
  var rcPath = '';
  try {
    final rc = File('${support.path}/pty/mkshrc');
    await rc.parent.create(recursive: true);
    await rc.writeAsString(
      mkshInteractiveRc(echoCommands: display == DebianPtyDisplay.scroll),
    );
    rcPath = rc.path;
  } catch (_) {
    // Without the file the shell still starts, just without line editing.
  }
  return PtyLaunch(
    executable: shell,
    arguments: const <String>['-i'],
    workingDirectory: dir,
    environment: PtyEnvironment.inherit(
      overrides: <String, String>{
        'HOME': dir,
        'TERM': 'xterm-256color',
        'ENV': rcPath,
        'PS1': r'$PWD $ ',
      },
    ),
    notice: 'Local shell ($shell) on a PTY, start directory: $dir',
  );
}
