/// The guest shell arguments for a shell that has a real terminal: the
/// pipe-mode launch turns line editing off (`--noediting`) because the app
/// edited the line itself; with a PTY the shell's own editor must stay on.
List<String> ptyShellArguments(List<String> arguments) =>
    arguments.where((argument) => argument != '--noediting').toList();

/// One-line text for how a PTY shell ended: `code 0`, `signal 9`.
String ptyExitDescription({int? code, int? signal}) {
  if (code != null) return 'code $code';
  if (signal != null) return 'signal $signal';
  return 'unknown';
}
