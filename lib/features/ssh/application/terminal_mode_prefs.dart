import 'package:shared_preferences/shared_preferences.dart';

/// How new "Local shell" and "Debian terminal" sessions edit what you type.
enum TerminalMode {
  /// The app edits the line itself (no pseudo terminal).
  classic,

  /// A real pseudo terminal: the shell edits the line itself.
  pty,
}

/// How the Debian PTY shell shows a command that is longer than the screen.
enum DebianPtyDisplay {
  /// The command wraps over several rows and is shown in full. Rotating the
  /// screen can leave blank rows or stop deletion at a row start, because the
  /// terminal re-flows the rows while bash redraws them.
  wrap,

  /// The command stays on one row and scrolls sideways, which survives
  /// rotation. After a long command is run, its full text is printed once
  /// (dimmed) so that copying the terminal text is complete.
  scroll,
}

/// Whether a new "Local shell" opens on a PTY. Android's own sh (mksh) can
/// only scroll a long command sideways; it cannot wrap it. So the local shell
/// uses the PTY only with the one-line choice, where its full commands are
/// printed after Enter; with "wrap" it opens as a classic session, which wraps
/// and shows every command in full.
bool localUsesPty(TerminalMode mode, DebianPtyDisplay display) =>
    mode == TerminalMode.pty && display == DebianPtyDisplay.scroll;

class TerminalModePrefs {
  const TerminalModePrefs._();

  static const String key = 'terminal_mode';
  static const String displayKey = 'debian_pty_display';

  static Future<TerminalMode> load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(key) == 'pty' ? TerminalMode.pty : TerminalMode.classic;
  }

  static Future<DebianPtyDisplay> loadDebianDisplay() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(displayKey) == 'scroll'
        ? DebianPtyDisplay.scroll
        : DebianPtyDisplay.wrap;
  }

  static Future<void> saveDebianDisplay(DebianPtyDisplay display) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      displayKey,
      display == DebianPtyDisplay.scroll ? 'scroll' : 'wrap',
    );
  }

  static Future<void> save(TerminalMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, mode == TerminalMode.pty ? 'pty' : 'classic');
  }
}
