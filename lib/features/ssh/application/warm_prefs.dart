import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// Settings of the warm Python runtime. The native side reads the same store
/// (as `flutter.` + the key) before every run, and restarts the warm server
/// when the list changed.
const String warmEnabledKey = 'debian_warm_enabled';
const String warmPreloadKey = 'debian_warm_preload';

/// Matches DEFAULT_PRELOAD on the native side.
const String warmDefaultPreload = 'numpy,matplotlib.pyplot';

final RegExp _moduleName =
    RegExp(r'^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*$');

/// The module names in [text], split like the native side does.
List<String> parsePreload(String text) => text
    .split(RegExp(r'[,，\s]+'))
    .where(_moduleName.hasMatch)
    .toSet()
    .toList();

class WarmSettings {
  const WarmSettings({required this.enabled, required this.preload});

  final bool enabled;
  final String preload;
}

/// A file that also turns the runtime on (used before there was a switch).
File _marker(String supportDir) => File('$supportDir/w/enabled');

Future<WarmSettings> loadWarmSettings(String supportDir) async {
  final prefs = await SharedPreferences.getInstance();
  return WarmSettings(
    enabled: (prefs.getBool(warmEnabledKey) ?? false) ||
        _marker(supportDir).existsSync(),
    preload: prefs.getString(warmPreloadKey) ?? warmDefaultPreload,
  );
}

Future<void> saveWarmSettings(String supportDir, WarmSettings value) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setBool(warmEnabledKey, value.enabled);
  await prefs.setString(warmPreloadKey, parsePreload(value.preload).join(','));
  // Otherwise the switch could not turn the runtime off.
  final marker = _marker(supportDir);
  if (!value.enabled && marker.existsSync()) await marker.delete();
}

/// Directories of the Debian guest that hold installed Python packages.
List<Directory> debianPackageDirs(String supportDir) {
  final root = '$supportDir/linux_like';
  final dirs = <Directory>[
    Directory('$root/user_site_packages'),
    Directory('$root/rootfs/usr/lib/python3/dist-packages'),
  ];
  final local = Directory('$root/rootfs/usr/local/lib');
  if (local.existsSync()) {
    for (final entry in local.listSync()) {
      if (entry is! Directory) continue;
      dirs
        ..add(Directory('${entry.path}/site-packages'))
        ..add(Directory('${entry.path}/dist-packages'));
    }
  }
  return dirs;
}

/// The names that can be imported from [dirs]: packages, modules and compiled
/// extensions. Private names and package metadata are left out.
List<String> importableModules(Iterable<Directory> dirs) {
  final names = <String>{};
  for (final dir in dirs) {
    if (!dir.existsSync()) continue;
    for (final entry in dir.listSync()) {
      final file = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      String name;
      if (entry is Directory) {
        name = file;
      } else if (file.endsWith('.py') || file.endsWith('.so')) {
        name = file.split('.').first;
      } else {
        continue;
      }
      if (name.startsWith('_') || name.contains('.')) continue;
      if (_moduleName.hasMatch(name)) names.add(name);
    }
  }
  return names.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}
