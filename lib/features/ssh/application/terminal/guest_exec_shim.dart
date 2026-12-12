import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'guest_exec_shim_source.dart';

/// The exec library that lets Debian start `#!` scripts (see
/// [guestExecShimSource]): where it lives, whether it is built, how to build it.
class GuestExecShim {
  const GuestExecShim._();

  /// Where the app puts the C source, as seen from inside Debian.
  static const String guestSourcePath = '/usr/local/share/pyrunner/exec-shim.c';

  /// Where the compiled library goes, as seen from inside Debian.
  static const String guestLibraryPath = '/usr/local/lib/pyrunner-exec.so';

  /// The one command that builds the library; run once in a Debian terminal.
  static const String compileCommand =
      'gcc -shared -fPIC -O2 -o $guestLibraryPath $guestSourcePath -ldl';

  /// The entry added to the guest environment while the library exists.
  static const String preloadEntry = 'LD_PRELOAD=$guestLibraryPath';

  static Future<Directory> _rootfs() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/linux_like/rootfs');
  }

  /// True when the compiled library is in the Debian file system.
  static Future<bool> isInstalled() async {
    try {
      final root = await _rootfs();
      return File('${root.path}$guestLibraryPath').existsSync();
    } catch (_) {
      return false;
    }
  }

  /// Writes the C source into Debian when it is missing or out of date.
  /// Best effort: without it the terminal still opens.
  static Future<void> ensureSource() async {
    try {
      final root = await _rootfs();
      if (!root.existsSync()) return;
      final file = File('${root.path}$guestSourcePath');
      if (file.existsSync() && file.readAsStringSync() == guestExecShimSource) {
        return;
      }
      await file.parent.create(recursive: true);
      await file.writeAsString(guestExecShimSource);
    } catch (_) {
      // Not writable right now; the next terminal tries again.
    }
  }
}
