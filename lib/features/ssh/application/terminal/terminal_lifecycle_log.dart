import 'dart:async';

import 'package:flutter/widgets.dart';

import 'terminal_session.dart';

/// A one-second timer that is late by at least this many seconds means the
/// whole app was not running (the system froze it), not just the screen off.
const int kFrozenGapSeconds = 3;

String frozenSummary(int seconds) => 'app was frozen for about ${seconds}s';

/// Tells the sessions whether the app is in the foreground. While it is in the
/// background a timer ticks once a second: a tick that comes late means the
/// system froze the app, which is written into the SSH session logs because it
/// explains a dropped connection.
class TerminalLifecycleLog with WidgetsBindingObserver {
  TerminalLifecycleLog._(this._sessions);

  static TerminalLifecycleLog? _instance;

  final List<TerminalSession> Function() _sessions;
  DateTime? _leftAt;
  DateTime? _lastTick;
  Timer? _ticker;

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

  void _log(String summary) {
    for (final session in _sessions()) {
      if (session.kind == 'ssh') session.logger.event('lifecycle', summary);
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
      _log(frozenSummary(gap));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final now = DateTime.now();
    final leftAt = _leftAt;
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
    if (foreground && leftAt != null) {
      final away = now.difference(leftAt);
      for (final session in sessions) {
        unawaited(session.onForeground(away));
      }
    }
  }
}
