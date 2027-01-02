import '../log/ansi.dart';

/// How a tmux client says it has ended, as it prints on the terminal.
enum TmuxExitKind {
  /// `[detached (from session NAME)]`: the client was detached. Either the
  /// person pressed the detach key, or another client attached to the same
  /// session with `-D` and pushed this one out. The programs keep running.
  detached,

  /// `[exited]`: the session has no window left, because everything in it
  /// ended.
  exited,

  /// `[server exited unexpectedly]` or `[lost server]`: the tmux server on the
  /// machine is gone (killed, out of memory, the machine restarted), and what
  /// ran in it with it.
  serverLost,

  /// `[terminated]`: the client was told to stop.
  terminated,

  /// `can't find session` / `no sessions`: an attach found nothing to attach
  /// to.
  notFound,
}

class TmuxExit {
  const TmuxExit(this.kind, [this.session]);

  final TmuxExitKind kind;

  /// The session named in a detach message, when it names one.
  final String? session;
}

final RegExp _marker = RegExp(
  r"\[(detached(?: \(from session ([^)\s]+)\))?|exited|server exited unexpectedly|lost server|terminated)\]|can't find session|no sessions",
);

/// What tmux said when its client ended, read from the last output of the
/// connection ([recentOutput], with control sequences). Null when it said
/// nothing: the connection was closed from outside, or tmux was not used.
TmuxExit? parseTmuxExit(String recentOutput) {
  final matches = _marker.allMatches(stripAnsi(recentOutput)).toList();
  if (matches.isEmpty) return null;
  final match = matches.last;
  final word = match.group(1);
  if (word == null) return const TmuxExit(TmuxExitKind.notFound);
  if (word.startsWith('detached')) {
    return TmuxExit(TmuxExitKind.detached, match.group(2));
  }
  return switch (word) {
    'exited' => const TmuxExit(TmuxExitKind.exited),
    'terminated' => const TmuxExit(TmuxExitKind.terminated),
    _ => const TmuxExit(TmuxExitKind.serverLost),
  };
}
