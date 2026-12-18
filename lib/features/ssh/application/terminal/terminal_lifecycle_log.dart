import 'dart:async';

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

/// A one-second timer that is late by at least this many seconds means the
/// whole app was not running (the system froze it), not just the screen off.
const int kFrozenGapSeconds = 3;

String frozenSummary(int seconds) => 'app was frozen for about ${seconds}s';

/// Writes app foreground/background changes into the logs of terminal sessions
/// so that a dropped connection can be matched against the time spent away,
/// and tells the sessions whether the app is in the foreground.
/// While the app is in the background it also ticks once a second: a tick that
/// comes late is logged as a freeze, which tells a frozen app apart from a
/// network that was cut.
class TerminalLifecycleLog with WidgetsBindingObserver {
  TerminalLifecycleLog._(this._sessions);

  static TerminalLifecycleLog? _instance;

  final List<TerminalSession> Function() _sessions;
  DateTime? _leftAt;
  DateTime? _lastTick;
  Timer? _ticker;
  AppLifecycleState? _state;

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

  /// SSH sessions are always written to (their state tells why a connection
  /// dropped); other sessions only while they are running.
  void _log(String summary, {String? detail}) {
    for (final session in _sessions()) {
      if (session.kind != 'ssh' && !session.isAlive) continue;
      session.logger.event(
        'lifecycle',
        summary,
        detail: detail ?? 'status=${session.status.name}',
      );
    }
  }

  void _startTicker(DateTime now) {
    if (_ticker != null) return;
    _lastTick = now;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final tickAt = DateTime.now();
      _reportGap(tickAt);
      _lastTick = tickAt;
    });
  }

  void _stopTicker(DateTime now) {
    final ticker = _ticker;
    if (ticker == null) return;
    _reportGap(now);
    ticker.cancel();
    _ticker = null;
    _lastTick = null;
  }

  void _reportGap(DateTime now) {
    final last = _lastTick;
    if (last == null) return;
    final gap = now.difference(last).inSeconds;
    if (gap >= kFrozenGapSeconds) {
      _log(frozenSummary(gap), detail: 'state=${_state?.name ?? 'unknown'}');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final now = DateTime.now();
    final leftAt = _leftAt;
    final summary = lifecycleSummary(state, leftAt, now);
    _state = state;
    final foreground = state == AppLifecycleState.resumed;
    final sessions = List<TerminalSession>.of(_sessions());
    for (final session in sessions) {
      session.noteAppState(foreground: foreground);
    }
    if (foreground) {
      _stopTicker(now);
      _leftAt = null;
    } else {
      _leftAt ??= now;
      _startTicker(now);
    }
    _log(summary);
    if (foreground && leftAt != null) {
      final away = now.difference(leftAt);
      for (final session in sessions) {
        unawaited(session.onForeground(away));
      }
    }
  }
}
