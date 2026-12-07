import 'package:flutter/widgets.dart';

import 'terminal_session.dart';

/// One-line description of an app lifecycle change for the session logs,
/// e.g. `paused` or `resumed after 12s in background`.
String lifecycleSummary(AppLifecycleState state, DateTime? leftAt, DateTime now) {
  if (state == AppLifecycleState.resumed && leftAt != null) {
    final seconds = now.difference(leftAt).inSeconds;
    return 'resumed after ${seconds}s away';
  }
  return state.name;
}

/// Writes app foreground/background changes into the logs of SSH sessions so
/// that a dropped connection can be matched against the time spent away.
/// Measurement only: it does not touch the connections.
class TerminalLifecycleLog with WidgetsBindingObserver {
  TerminalLifecycleLog._(this._sessions);

  static TerminalLifecycleLog? _instance;

  final List<TerminalSession> Function() _sessions;
  DateTime? _leftAt;

  /// Registers once; safe to call again and safe without a Flutter binding.
  static void ensureInstalled(List<TerminalSession> Function() sessions) {
    if (_instance != null) return;
    try {
      final observer = TerminalLifecycleLog._(sessions);
      WidgetsBinding.instance.addObserver(observer);
      _instance = observer;
    } catch (_) {
      // No binding (plain unit tests): nothing to observe.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final now = DateTime.now();
    final summary = lifecycleSummary(state, _leftAt, now);
    if (state == AppLifecycleState.resumed) {
      _leftAt = null;
    } else {
      _leftAt ??= now;
    }
    for (final session in _sessions()) {
      if (session.kind != 'ssh') continue;
      session.logger.event(
        'lifecycle',
        summary,
        detail: 'status=${session.status.name}',
      );
    }
  }
}
