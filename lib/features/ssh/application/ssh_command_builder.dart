/// Pure helpers that build the shell snippets used for remote runs.
library;

import '../domain/ssh_profile.dart';

/// Quotes [value] for a POSIX shell.
String shQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

/// Quotes a remote path. A leading `~` is expanded through `$HOME` so that it
/// still works inside quotes.
String shQuotePath(String path) {
  final trimmed = path.trim();
  if (trimmed.isEmpty || trimmed == '~') return r'"$HOME"';
  if (trimmed.startsWith('~/')) {
    final rest = trimmed.substring(2);
    if (rest.isEmpty) return r'"$HOME"';
    return '"\$HOME"/${shQuote(rest)}';
  }
  return shQuote(trimmed);
}

/// Reduces [name] to a file name that is safe to use under the remote
/// directory (no directories, no control characters).
String safeRemoteFileName(String name) {
  var base = name.trim().replaceAll('\\', '/').split('/').last;
  base = base.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), '_');
  if (base.isEmpty || base == '.' || base == '..') base = 'script.py';
  return base;
}

/// Command that reads the script from stdin and stores it on the remote host.
String buildUploadCommand({
  required String remoteDir,
  required String fileName,
}) {
  final dir = shQuotePath(remoteDir);
  return 'mkdir -p $dir && cat > $dir/${shQuote(fileName)}';
}

/// Command that runs the uploaded script and prints its exit code.
String buildRunCommand({
  required String remoteDir,
  required String fileName,
  String pythonCommand = 'python3',
}) {
  final dir = shQuotePath(remoteDir);
  final python = _cleanPythonCommand(pythonCommand);
  return 'cd $dir && PYTHONUNBUFFERED=1 $python ${shQuote(fileName)}; '
      r'''status=$?; printf '\n[exit code %s]\n' "$status"''';
}

String _cleanPythonCommand(String value) {
  final cleaned = value.replaceAll(RegExp(r'[\r\n]'), ' ').trim();
  return cleaned.isEmpty ? 'python3' : cleaned;
}

/// The tmux session a tab uses: the host's base name for the first tab of a
/// host, `base-2`, `base-3`, ... for further tabs open at the same time. The
/// name is the same after a reconnect or an app restart, which is what lets a
/// reconnect find the session again.
String tmuxSessionFor(String base, int slot) {
  final name = isValidTmuxSessionName(base) ? base : kDefaultTmuxSession;
  return slot <= 1 ? name : '$name-$slot';
}

final RegExp _tmuxFullName = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_-]{0,31}$');

void _checkTmuxName(String sessionName) {
  if (!_tmuxFullName.hasMatch(sessionName)) {
    throw ArgumentError.value(sessionName, 'sessionName', 'not a valid name');
  }
}

const String _tmuxPath =
    r'PATH="$PATH:/usr/local/bin:/opt/homebrew/bin"; export PATH; ';

/// The command that starts the interactive shell inside tmux, for the SSH
/// "exec" request:
///
/// * `new-session -A` attaches to the session if it exists and creates it
///   otherwise, so a reconnect continues where the connection was lost.
/// * `-D` detaches any client still attached to it: the previous connection
///   may not be known to be dead by the server yet, and its size would
///   otherwise limit the new one.
/// * It goes through `sh -c '...'` so that it works whatever the login shell
///   of the user is (fish, csh, ...), and only uses double quotes and no `!`
///   inside, so that single quoting is safe in all of them.
/// * Without tmux on the server the user gets a plain login shell and a
///   notice, instead of a session that ends at once.
///
/// [sessionName] is checked here again and must be letters, digits, `_`, `-`.
String buildTmuxShellCommand(String sessionName) {
  _checkTmuxName(sessionName);
  const notice =
      '[tmux was not found on the server: this is a plain shell and it ends '
      'when the connection drops]';
  return "sh -c 'PATH=\"\$PATH:/usr/local/bin:/opt/homebrew/bin\"; export PATH; "
      'if command -v tmux >/dev/null 2>&1; then '
      'exec tmux new-session -A -D -s $sessionName; '
      'else echo "$notice" >&2; exec "\${SHELL:-/bin/sh}" -l; fi\'';
}

/// The tmux session a script run uses: `run-` and the script's name without
/// its extension, reduced to letters, digits, `_` and `-`. Running the same
/// script again while it still runs attaches to that run; a reconnect finds
/// its run again by this name.
String tmuxRunSessionName(String fileName) {
  final base = safeRemoteFileName(fileName);
  final dot = base.lastIndexOf('.');
  final stem = dot > 0 ? base.substring(0, dot) : base;
  var slug = stem.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  if (slug.length > 24) slug = slug.substring(0, 24);
  if (slug.isEmpty) slug = 'script';
  return 'run-$slug';
}

/// Stores the small runner file for [sessionName] on the server. tmux starts
/// this file, so that the run command (with the script name and directory,
/// which may hold any characters) never has to be quoted inside the tmux
/// command.
String buildRunnerUploadCommand(String sessionName) {
  _checkTmuxName(sessionName);
  return 'mkdir -p "\$HOME/.pyrunner" && '
      'cat > "\$HOME/.pyrunner/$sessionName.sh"';
}

/// What the runner file holds: the run command, then a wait for Enter. Without
/// the wait the run's last screen would disappear with the tmux session the
/// moment the script ends.
String buildRunnerScript({
  required String remoteDir,
  required String fileName,
  String pythonCommand = 'python3',
}) {
  final run = buildRunCommand(
    remoteDir: remoteDir,
    fileName: fileName,
    pythonCommand: pythonCommand,
  );
  return '$run\n'
      r"printf '[press Enter to close]\n'"
      '\nread _answer\n';
}

/// Starts the runner file of [sessionName] in a tmux session of that name, for
/// the SSH "exec" request. With [attachOnly] it only attaches to the session,
/// which is what a reconnect does: starting the script again after it had
/// finished would run it twice. Same quoting rules as [buildTmuxShellCommand].
String buildTmuxRunCommand(String sessionName, {bool attachOnly = false}) {
  _checkTmuxName(sessionName);
  final runner = '\$HOME/.pyrunner/$sessionName.sh';
  final tmuxPart = attachOnly
      ? 'exec tmux attach-session -t =$sessionName'
      : 'exec tmux new-session -A -D -s $sessionName "sh \\"$runner\\""';
  final otherwise = attachOnly
      ? 'echo "[tmux was not found on the server]" >&2; exit 1'
      : 'exec sh "$runner"';
  return "sh -c '$_tmuxPath"
      'if command -v tmux >/dev/null 2>&1; then $tmuxPart; '
      'else $otherwise; fi\'';
}
