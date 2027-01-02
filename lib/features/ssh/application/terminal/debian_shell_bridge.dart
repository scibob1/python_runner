import 'package:flutter/services.dart';

import '../local_shell_prefs.dart';
import '../proot_debug_prefs.dart';
import 'apt_defaults.dart';
import 'debian_shell_support.dart';
import 'guest_exec_shim.dart';
import 'pyrun_command.dart';

/// The native calls behind the Debian terminal and the Debian runtime settings.
class DebianShellBridge {
  const DebianShellBridge();

  static const MethodChannel _channel = MethodChannel(
    'com.daozhang.py/native_bridge',
  );

  /// Builds the proot command line and environment of a new interactive shell.
  /// Without [workingDir] it starts in the saved Debian start directory.
  Future<DebianShellLaunch> prepare({String? workingDir}) async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'prepareLinuxLikeShell',
      <String, Object?>{
        'workingDir': workingDir ?? await LocalShellPrefs.loadDebianStartDir(),
      },
    );
    if (raw == null) {
      throw StateError('The native side returned no launch description');
    }
    var launch = DebianShellLaunch.fromMap(raw);
    final extra = prootDebugEnvironment(await ProotDebugPrefs.load());
    if (extra.isNotEmpty) launch = launch.withEnvironment(extra);
    await GuestExecShim.ensureSource();
    await AptDefaults.ensure();
    await PyrunCommand.ensure();
    if (await GuestExecShim.isInstalled()) {
      launch = launch.withGuestEnvironment(const <String>[
        GuestExecShim.preloadEntry,
      ]);
    }
    return launch;
  }

  /// Gives the shell's temporary proot directory back; never throws.
  Future<void> release(String tempDir) async {
    if (tempDir.isEmpty) return;
    try {
      await _channel.invokeMethod<Object?>(
        'releaseLinuxLikeShell',
        <String, Object?>{'tempDir': tempDir},
      );
    } catch (_) {
      // The directory is pruned on the next run anyway.
    }
  }

  /// Everything the runtime reports about itself (paths, compat mode, self-check probes).
  Future<Map<String, String>> runtimeInfo() async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'getLinuxLikeRuntimeInfo',
    );
    final info = <String, String>{};
    raw?.forEach((key, value) {
      if (key != null) info[key.toString()] = value?.toString() ?? '';
    });
    return info;
  }
}
