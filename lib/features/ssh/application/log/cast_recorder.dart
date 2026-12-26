import 'dart:collection';
import 'dart:convert';

import 'log_redaction.dart';

/// One piece of terminal output and when it appeared.
class CastEvent {
  const CastEvent(this.at, this.data);

  final Duration at;
  final String data;
}

/// The raw output of one terminal with its timing, for replaying it. Kept in
/// memory only; the oldest output is dropped past [maxChars].
class CastRecorder {
  CastRecorder({this.maxChars = 1000000});

  final int maxChars;
  final Queue<CastEvent> _events = Queue<CastEvent>();
  final Stopwatch _clock = Stopwatch();
  int _chars = 0;
  bool _truncated = false;

  bool get truncated => _truncated;

  List<CastEvent> get events => List<CastEvent>.of(_events);

  void add(String data) {
    if (data.isEmpty) return;
    if (!_clock.isRunning) _clock.start();
    _events.add(CastEvent(_clock.elapsed, data));
    _chars += data.length;
    while (_chars > maxChars && _events.length > 1) {
      _chars -= _events.removeFirst().data.length;
      _truncated = true;
    }
  }
}

/// The asciicast v2 text of [events].
String toAsciicast(
  List<CastEvent> events, {
  required int width,
  required int height,
  required String title,
}) {
  final start = events.isEmpty ? Duration.zero : events.first.at;
  final out = StringBuffer()
    ..writeln(
      jsonEncode(<String, Object>{
        'version': 2,
        'width': width,
        'height': height,
        'title': title,
      }),
    );
  for (final event in events) {
    final seconds = (event.at - start).inMicroseconds / 1000000;
    out.writeln(jsonEncode(<Object>[seconds, 'o', event.data]));
  }
  return out.toString();
}

final RegExp _escape = RegExp(
  r'\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[ -/]*[0-~])',
);

/// The name after `user@` (Kali writes `user㉿host`).
final RegExp _promptHost =
    RegExp(r'(?<=[A-Za-z0-9_.\-][@㉿])[A-Za-z0-9][A-Za-z0-9_.\-]*');

final List<RegExp> _addresses = <RegExp>[
  RegExp(r'(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])'),
  // IPv6 in full, and MAC addresses; a time of day has too few colons.
  RegExp(r'(?<![\w:])(?:[0-9A-Fa-f]{1,4}:){4,7}[0-9A-Fa-f]{1,4}(?![\w:])'),
  // IPv6 shortened with `::`. Something has to precede it, so that Python's
  // `[::-1]` stays.
  RegExp(
    r'(?<![\w:])[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*::'
    r'(?:[0-9A-Fa-f]{1,4}(?::[0-9A-Fa-f]{1,4})*)?(?![\w:])',
  ),
  RegExp(r'(?<=\bport )\d+', caseSensitive: false),
  RegExp(r'(?<=Last login: [^\r\n]{0,60} from )[^\s]+'),
];

/// Removes server names and addresses from [events], as far as they can be
/// recognised: [hosts], whatever follows `user@` in the output (and every other
/// mention of it), IP and MAC addresses, ports (also a bare [port]), and
/// window titles. Matching is
/// done on the visible text of the whole recording, so colors and chunk borders
/// do not hide a name. This is best effort, not a guarantee.
List<CastEvent> redactCast(
  List<CastEvent> events, {
  Iterable<String> hosts = const <String>[],
  int? port,
}) {
  final full = events.map((event) => event.data).join();
  final dropped = List<bool>.filled(full.length, false);
  final marks = <int>{};

  // The visible text, and where each of its characters is in [full].
  final visible = StringBuffer();
  final origin = <int>[];
  void keep(int from, int to) {
    visible.write(full.substring(from, to));
    for (var i = from; i < to; i++) {
      origin.add(i);
    }
  }

  var last = 0;
  for (final match in _escape.allMatches(full)) {
    keep(last, match.start);
    // Window titles usually read user@host: path.
    if (match[0]!.startsWith('\x1b]')) {
      dropped.fillRange(match.start, match.end, true);
    }
    last = match.end;
  }
  keep(last, full.length);
  final text = visible.toString();

  void hide(Match match) {
    if (match.end <= match.start) return;
    marks.add(origin[match.start]);
    for (var i = match.start; i < match.end; i++) {
      dropped[origin[i]] = true;
    }
  }

  final names = <String>{
    ...hosts,
    for (final match in _promptHost.allMatches(text)) match[0]!,
  }..removeWhere((name) => name.length < 2);
  for (final name in names) {
    RegExp(
      '(?<![A-Za-z0-9])${RegExp.escape(name)}(?![A-Za-z0-9])',
      caseSensitive: false,
    ).allMatches(text).forEach(hide);
  }
  for (final pattern in _addresses) {
    pattern.allMatches(text).forEach(hide);
  }
  if (port != null) {
    RegExp('(?<=:|-p |-P )$port(?![0-9])').allMatches(text).forEach(hide);
  }

  final result = <CastEvent>[];
  var offset = 0;
  for (final event in events) {
    final out = StringBuffer();
    for (var i = offset; i < offset + event.data.length; i++) {
      if (marks.contains(i)) out.write('***');
      if (!dropped[i]) out.write(full[i]);
    }
    offset += event.data.length;
    result.add(CastEvent(event.at, redactSecrets(out.toString())));
  }
  return result;
}
