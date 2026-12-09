import 'package:shared_preferences/shared_preferences.dart';

/// How new "Local shell" and "Debian terminal" sessions edit what you type.
enum TerminalMode {
  /// The app edits the line itself (no pseudo terminal).
  classic,

  /// A real pseudo terminal: the shell edits the line itself.
  pty,
}

class TerminalModePrefs {
  const TerminalModePrefs._();

  static const String key = 'terminal_mode';

  static Future<TerminalMode> load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(key) == 'pty' ? TerminalMode.pty : TerminalMode.classic;
  }

  static Future<void> save(TerminalMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, mode == TerminalMode.pty ? 'pty' : 'classic');
  }
}
