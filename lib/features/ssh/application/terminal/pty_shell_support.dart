/// Guest environment for the Debian PTY shell.
///
/// With [scroll] bash keeps a long command on one screen line and scrolls it
/// sideways. Wrapped rows are what go wrong when the window size changes
/// (rotation, keyboard), because the terminal re-flows them while the shell
/// redraws them. The sideways view hides part of the command in the terminal
/// text, so PS0 (shown after Enter, before the command runs) prints the full
/// command once, dimmed, when it is about as long as the screen is wide. The
/// newline is followed by the colour reset because `$(...)` drops trailing
/// newlines, and the command's own output would otherwise overwrite the line.
/// Without [scroll] nothing is added: bash wraps long commands.
List<String> ptyGuestEnvironment({required bool scroll}) {
  if (!scroll) return const <String>[];
  return const <String>[
    "PROMPT_COMMAND=bind 'set horizontal-scroll-mode on' 2>/dev/null; "
        'unset PROMPT_COMMAND',
    r"PS0=$(c=$(history 1 | sed 's/^ *[0-9]* *//'); "
        r'''[ ${#c} -ge $((${COLUMNS:-80} - 6)) ] && printf '\033[2m%s\n\033[0m' "$c")''',
  ];
}

/// Start-up file for Android's own sh (mksh) on a PTY: line editing on, and
/// Tab completes. Without it the shell has no cursor movement or completion.
///
/// mksh scrolls a long command sideways and has no hook that runs before a
/// command, so the only way to get the full text into the terminal is
/// `set -v`: every command is printed once more, in full, as it is read.
String mkshInteractiveRc({required bool echoCommands}) =>
    "set -o emacs\nbind '^I=complete'\n${echoCommands ? 'set -v\n' : ''}";

/// The guest shell arguments for a shell that has a real terminal: the
/// pipe-mode launch turns line editing off (`--noediting`) because the app
/// edited the line itself; with a PTY the shell's own editor must stay on.
///
/// With [shell] and [guestEnvironment], the `NAME=value` entries are put in
/// front of the shell program, where `env -i` takes them.
List<String> ptyShellArguments(
  List<String> arguments, {
  String? shell,
  List<String> guestEnvironment = const <String>[],
}) {
  final result = arguments
      .where((argument) => argument != '--noediting')
      .toList();
  if (shell == null || guestEnvironment.isEmpty) return result;
  final index = result.indexOf(shell);
  if (index <= 0) return result;
  result.insertAll(index, guestEnvironment);
  return result;
}

/// One-line text for how a PTY shell ended: `code 0`, `signal 9`.
String ptyExitDescription({int? code, int? signal}) {
  if (code != null) return 'code $code';
  if (signal != null) return 'signal $signal';
  return 'unknown';
}
