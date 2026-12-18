import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal_mode_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));
  tearDown(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('the classic mode is the default', () async {
    expect(await TerminalModePrefs.load(), TerminalMode.classic);
  });

  test('long PTY commands wrap by default and the choice is kept', () async {
    expect(await TerminalModePrefs.loadLineDisplay(), PtyLineDisplay.wrap);
    await TerminalModePrefs.saveLineDisplay(PtyLineDisplay.scroll);
    expect(await TerminalModePrefs.loadLineDisplay(), PtyLineDisplay.scroll);
  });

  test('a choice stored before the rename is still read', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'debian_pty_display': 'scroll',
    });
    expect(await TerminalModePrefs.loadLineDisplay(), PtyLineDisplay.scroll);
    expect(await TerminalModePrefs.loadDebianDisplay(), PtyLineDisplay.scroll);
  });

  test('the local shell opens on a PTY only for PTY mode with one-line display',
      () {
    expect(localUsesPty(TerminalMode.pty, PtyLineDisplay.scroll), isTrue);
    expect(localUsesPty(TerminalMode.pty, PtyLineDisplay.wrap), isFalse);
    expect(localUsesPty(TerminalMode.classic, PtyLineDisplay.scroll), isFalse);
    expect(localUsesPty(TerminalMode.classic, PtyLineDisplay.wrap), isFalse);
  });

  test('the chosen mode is remembered', () async {
    await TerminalModePrefs.save(TerminalMode.pty);
    expect(await TerminalModePrefs.load(), TerminalMode.pty);
    await TerminalModePrefs.save(TerminalMode.classic);
    expect(await TerminalModePrefs.load(), TerminalMode.classic);
  });
}
