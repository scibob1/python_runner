import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Small apt settings written into the Debian file system:
///
/// * `Dpkg::Use-Pty "0"`: dpkg tries to open its own pseudo terminal, which
///   fails under proot and prints a warning on every install.
/// * `/etc/apt/preferences.d` is created; apt warns when it is missing.
///
/// Also `/dev/shm`: the app does not bind the host `/dev`, and without this
/// directory `multiprocessing` cannot create its semaphores.
class AptDefaults {
  const AptDefaults._();

  /// As seen from inside Debian.
  static const String guestConfigPath = '/etc/apt/apt.conf.d/99python-runner';

  static const String guestPreferencesDir = '/etc/apt/preferences.d';

  static const String guestShmDir = '/dev/shm';

  static const String configText =
      '// Written by Python Runner: dpkg cannot open a pseudo terminal under proot.\n'
      'Dpkg::Use-Pty "0";\n';

  /// Best effort: without it the terminal still opens and apt only warns.
  static Future<void> ensure() async {
    try {
      final support = await getApplicationSupportDirectory();
      final root = Directory('${support.path}/linux_like/rootfs');
      if (!root.existsSync()) return;
      await Directory('${root.path}$guestShmDir').create(recursive: true);
      await Directory('${root.path}$guestPreferencesDir')
          .create(recursive: true);
      final file = File('${root.path}$guestConfigPath');
      if (file.existsSync() && file.readAsStringSync() == configText) return;
      await file.parent.create(recursive: true);
      await file.writeAsString(configText);
    } catch (_) {
      // Not writable right now; the next terminal tries again.
    }
  }
}
