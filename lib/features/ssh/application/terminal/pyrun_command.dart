import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// The `pyrun` command of the Debian terminal: runs a script in the warm Python
/// runtime when its server is up, otherwise like `python3`. It only hands over
/// to `pyrunner_warm_client.py`, which the native side copies to the hooks
/// directory before every start.
class PyrunCommand {
  const PyrunCommand._();

  /// As seen from inside Debian.
  static const String guestPath = '/usr/local/bin/pyrun';

  /// [supportDir] is bound into Debian under the same path.
  static String script(String supportDir) => '#!/bin/sh\n'
      '# Written by Python Runner.\n'
      'exec python3 -B -S '
      "'$supportDir/python_hooks/pyrunner_warm_client.py' "
      "file --socket '$supportDir/w/s' \"\$@\"\n";

  /// Best effort: without it the terminal still opens.
  static Future<void> ensure() async {
    try {
      final support = (await getApplicationSupportDirectory()).path;
      final root = Directory('$support/linux_like/rootfs');
      if (!root.existsSync()) return;
      final file = File('${root.path}$guestPath');
      final text = script(support);
      if (file.existsSync() && file.readAsStringSync() == text) return;
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
      await Process.run('chmod', ['755', file.path]);
    } catch (_) {
      // Not writable right now; the next terminal tries again.
    }
  }
}
