import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal_mode_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));
  tearDown(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('the classic mode is the default', () async {
    expect(await TerminalModePrefs.load(), TerminalMode.classic);
  });

  test('long Debian PTY commands wrap by default and the choice is kept',
      () async {
    expect(await TerminalModePrefs.loadDebianDisplay(), DebianPtyDisplay.wrap);
    await TerminalModePrefs.saveDebianDisplay(DebianPtyDisplay.scroll);
    expect(
      await TerminalModePrefs.loadDebianDisplay(),
      DebianPtyDisplay.scroll,
    );
  });

  test('the local shell opens on a PTY only for PTY mode with one-line display',
      () {
    expect(
      localUsesPty(TerminalMode.pty, DebianPtyDisplay.scroll),
      isTrue,
    );
    expect(localUsesPty(TerminalMode.pty, DebianPtyDisplay.wrap), isFalse);
    expect(localUsesPty(TerminalMode.classic, DebianPtyDisplay.scroll), isFalse);
    expect(localUsesPty(TerminalMode.classic, DebianPtyDisplay.wrap), isFalse);
  });

  test('the chosen mode is remembered', () async {
    await TerminalModePrefs.save(TerminalMode.pty);
    expect(await TerminalModePrefs.load(), TerminalMode.pty);
    await TerminalModePrefs.save(TerminalMode.classic);
    expect(await TerminalModePrefs.load(), TerminalMode.classic);
  });
}
