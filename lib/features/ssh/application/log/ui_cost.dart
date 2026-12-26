/// Adds up how long the synchronous work behind terminal output and logging
/// keeps the UI thread busy. In memory only; holds names and times, never text.
class UiCost {
  UiCost._();

  static final Map<String, _Cost> _costs = <String, _Cost>{};
  static final Stopwatch _since = Stopwatch()..start();

  /// Runs [action] and counts its time under [name].
  static T measure<T>(String name, T Function() action) {
    final watch = Stopwatch()..start();
    try {
      return action();
    } finally {
      add(name, watch.elapsed);
    }
  }

  static void add(String name, Duration time) {
    final cost = _costs.putIfAbsent(name, _Cost.new);
    final micros = time.inMicroseconds;
    cost.count++;
    cost.total += micros;
    if (micros > cost.max) cost.max = micros;
  }

  static void reset() {
    _costs.clear();
    _since.reset();
  }

  /// One line per name, the most expensive first.
  static String report() {
    String ms(int micros) => (micros / 1000).toStringAsFixed(1);
    final entries = _costs.entries.toList()
      ..sort((a, b) => b.value.total.compareTo(a.value.total));
    return <String>[
      'since reset: ${_since.elapsedMilliseconds} ms',
      for (final e in entries)
        '${e.key}: total ${ms(e.value.total)} ms, '
            'count ${e.value.count}, max ${ms(e.value.max)} ms',
    ].join('\n');
  }
}

class _Cost {
  int count = 0;
  int total = 0;
  int max = 0;
}
