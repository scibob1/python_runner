import 'dart:math';

/// How long to wait before the next automatic reconnect: exponential growth
/// from [base] up to [cap], with "equal jitter" (half of the delay is fixed,
/// half is random). The random part keeps many clients that lost the same
/// server from coming back at the same moment; the fixed part keeps a retry
/// from firing at once. After [maxAttempts] it gives up.
///
/// Call [reset] once a connection has proved stable, not right after it opens:
/// a connection that dies again at once must keep the delay growing.
class ReconnectBackoff {
  ReconnectBackoff({
    this.base = const Duration(seconds: 1),
    this.cap = const Duration(seconds: 30),
    this.maxAttempts = 12,
    Random? random,
  }) : _random = random ?? Random();

  final Duration base;
  final Duration cap;
  final int maxAttempts;
  final Random _random;
  int _attempts = 0;

  /// Delays handed out since the last [reset].
  int get attempts => _attempts;

  bool get exhausted => _attempts >= maxAttempts;

  /// The delay before the next attempt, or null when [maxAttempts] is used up.
  Duration? next() {
    if (exhausted) return null;
    final growth = 1 << (_attempts < 20 ? _attempts : 20);
    final ceiling = min(cap.inMilliseconds, base.inMilliseconds * growth);
    _attempts++;
    final half = ceiling ~/ 2;
    return Duration(milliseconds: half + _random.nextInt(half + 1));
  }

  void reset() => _attempts = 0;
}
