import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/ssh_profile.dart';
import 'debian_shell_bridge.dart';
import 'debian_shell_session.dart';
import 'local_shell_session.dart';
import 'pty_launchers.dart';
import 'pty_shell_session.dart';
import 'ssh_session.dart';
import 'terminal_lifecycle_log.dart';
import 'terminal_locale.dart';
import 'terminal_session.dart';

/// All open terminal sessions. They keep running while no terminal page is
/// shown, and the AI works with the very same objects.
class TerminalSessionManager extends ChangeNotifier {
  TerminalSessionManager._();

  static final TerminalSessionManager instance = TerminalSessionManager._();

  static const int maxSessions = 8;

  final List<TerminalSession> _sessions = <TerminalSession>[];
  int _counter = 0;

  List<TerminalSession> get sessions =>
      List<TerminalSession>.unmodifiable(_sessions);

  TerminalSession? byId(String id) {
    for (final session in _sessions) {
      if (session.id == id) return session;
    }
    return null;
  }

  void _makeRoom() {
    if (_sessions.length < maxSessions) return;
    final index = _sessions.indexWhere((s) => !s.isAlive);
    if (index < 0) {
      throw StateError('At most $maxSessions terminals can be open at once');
    }
    final old = _sessions.removeAt(index);
    old.removeListener(notifyListeners);
    old.dispose();
  }

  T _add<T extends TerminalSession>(T session) {
    TerminalLifecycleLog.ensureInstalled(() => sessions);
    session.addListener(notifyListeners);
    _sessions.add(session);
    notifyListeners();
    return session;
  }

  LocalShellSession createLocal() {
    _makeRoom();
    final n = ++_counter;
    return _add(LocalShellSession(id: 'local-$n', title: 'Shell $n'));
  }

  DebianShellSession createDebian() {
    _makeRoom();
    final n = ++_counter;
    return _add(DebianShellSession(id: 'debian-$n', title: 'Debian $n'));
  }

  /// The Debian guest shell on a real PTY. When the PTY cannot be opened the
  /// session is replaced by a classic one (see [_fallBackToClassic]).
  PtyShellSession createPtyDebian() {
    _makeRoom();
    final n = ++_counter;
    const bridge = DebianShellBridge();
    final session = PtyShellSession(
      id: 'pty-debian-$n',
      title: 'Debian PTY $n',
      kind: 'debian-pty',
      launcher: () => debianPtyLaunch(bridge),
      release: bridge.release,
    );
    session.onStartFailed = (reason) => _fallBackToClassic(session, reason);
    return _add(session);
  }

  /// Android's own sh on a real PTY, with the same fallback.
  PtyShellSession createPtyLocal() {
    _makeRoom();
    final n = ++_counter;
    final session = PtyShellSession(
      id: 'pty-local-$n',
      title: 'Shell PTY $n',
      kind: 'local-pty',
      launcher: localPtyLaunch,
    );
    session.onStartFailed = (reason) => _fallBackToClassic(session, reason);
    return _add(session);
  }

  /// A PTY that could not be opened is replaced by the classic session of the
  /// same kind, which needs no pseudo terminal, with a note on its screen.
  void _fallBackToClassic(PtyShellSession failed, String reason) {
    if (!_sessions.remove(failed)) return;
    failed.removeListener(notifyListeners);
    unawaited(failed.close().whenComplete(failed.dispose));
    final n = ++_counter;
    final TerminalSession replacement = failed.kind == 'debian-pty'
        ? DebianShellSession(id: 'debian-$n', title: 'Debian $n')
        : LocalShellSession(id: 'local-$n', title: 'Shell $n');
    replacement.info(
      tr(
        'PTY 模式无法启动（$reason），已改用传统模式。',
        'The PTY mode could not start ($reason); using the classic mode instead.',
      ),
    );
    replacement.logger.event(
      'session',
      'PTY could not start, using the classic mode',
      detail: reason,
    );
    replacement.addListener(notifyListeners);
    _sessions.add(replacement);
    unawaited(replacement.start());
    notifyListeners();
  }

  /// The lowest tab number of [profile] that no other tmux tab of it has. A
  /// tab keeps its number (and so its tmux session on the server) as long as
  /// it exists, also while it is disconnected, so that reconnecting it cannot
  /// push out a newer tab. Plain tabs use no tmux session and take no number:
  /// the first tmux tab gets the same session after the app was restarted.
  int _freeTmuxSlot(SshProfile profile) {
    final used = <int>{
      for (final session in _sessions)
        if (session is SshSession &&
            session.task == null &&
            session.profile.useTmux &&
            session.profile.id == profile.id)
          session.tmuxSlot,
    };
    var slot = 1;
    while (used.contains(slot)) {
      slot++;
    }
    return slot;
  }

  SshSession createSsh(SshProfile profile, {SshRemoteTask? task}) {
    _makeRoom();
    final n = ++_counter;
    return _add(
      SshSession(
        id: 'ssh-$n',
        profile: profile,
        task: task,
        tmuxSlot: task == null && profile.useTmux ? _freeTmuxSlot(profile) : 1,
      ),
    );
  }

  Future<void> remove(String id) async {
    final session = byId(id);
    if (session == null) return;
    _sessions.remove(session);
    session.removeListener(notifyListeners);
    await session.close();
    session.dispose();
    notifyListeners();
  }
}
