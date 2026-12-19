import 'package:shared_preferences/shared_preferences.dart';

/// How much proot tells about what it does. For finding why something fails
/// inside the Debian guest; off in normal use.
enum ProotDebugLevel { off, brief, detailed }

/// The environment to add for proot: nothing when off, else PROOT_VERBOSE.
Map<String, String> prootDebugEnvironment(ProotDebugLevel level) =>
    switch (level) {
      ProotDebugLevel.off => const <String, String>{},
      ProotDebugLevel.brief => const <String, String>{'PROOT_VERBOSE': '1'},
      ProotDebugLevel.detailed => const <String, String>{'PROOT_VERBOSE': '3'},
    };

class ProotDebugPrefs {
  const ProotDebugPrefs._();

  static const String key = 'proot_debug';

  static Future<ProotDebugLevel> load() async {
    final prefs = await SharedPreferences.getInstance();
    return switch (prefs.getString(key)) {
      'brief' => ProotDebugLevel.brief,
      'detailed' => ProotDebugLevel.detailed,
      _ => ProotDebugLevel.off,
    };
  }

  static Future<void> save(ProotDebugLevel level) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, level.name);
  }
}
