import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'log_redaction.dart';

/// One piece of terminal output and when it appeared.
class CastEvent {
  const CastEvent(this.at, this.data);

  final Duration at;
  final String data;
}

/// A saved recording, ready to replay.
class CastRecording {
  const CastRecording({
    required this.width,
    required this.height,
    required this.events,
  });

  final int width;
  final int height;
  final List<CastEvent> events;
}

/// One recording file in the list.
class CastEntry {
  const CastEntry({
    required this.file,
    required this.name,
    required this.bytes,
  });

  final File file;

  /// `20261226-180312-debian-pty-1`: start time, kind and number.
  final String name;
  final int bytes;

  String get title {
    final match = RegExp(r'^(\d{4})(\d\d)(\d\d)-(\d\d)(\d\d)(\d\d)-(.*)$')
        .firstMatch(name);
    if (match == null) return name;
    return '${match[2]}-${match[3]} ${match[4]}:${match[5]}:${match[6]}  '
        '${match[7]}';
  }
}

/// Terminal recordings on disk, one asciicast v2 file per session.
class CastStore {
  CastStore(
    this.directory, {
    this.maxFileBytes = 2 * 1024 * 1024,
    this.maxTotalBytes = 20 * 1024 * 1024,
  });

  final Directory directory;
  final int maxFileBytes;
  final int maxTotalBytes;

  /// Newest first.
  Future<List<CastEntry>> list() async {
    if (!await directory.exists()) return <CastEntry>[];
    final entries = <CastEntry>[];
    await for (final file in directory.list()) {
      if (file is! File || !file.path.endsWith('.cast')) continue;
      final name = file.uri.pathSegments.last;
      entries.add(
        CastEntry(
          file: file,
          name: name.substring(0, name.length - '.cast'.length),
          bytes: await file.length(),
        ),
      );
    }
    entries.sort((a, b) => b.name.compareTo(a.name));
    return entries;
  }

  /// Lines that cannot be read (a write cut short) are skipped.
  Future<CastRecording> read(File file) async {
    var width = 80;
    var height = 24;
    final events = <CastEvent>[];
    final text = utf8.decode(await file.readAsBytes(), allowMalformed: true);
    for (final line in const LineSplitter().convert(text)) {
      try {
        final value = jsonDecode(line);
        if (value is Map) {
          width = (value['width'] as num).toInt();
          height = (value['height'] as num).toInt();
        } else if (value is List) {
          final micros = ((value[0] as num) * 1000000).round();
          events.add(
            CastEvent(Duration(microseconds: micros), value[2] as String),
          );
        }
      } catch (_) {
        continue;
      }
    }
    return CastRecording(width: width, height: height, events: events);
  }

  Future<void> delete(CastEntry entry) async {
    if (await entry.file.exists()) await entry.file.delete();
  }

  Future<void> deleteAll() async {
    for (final entry in await list()) {
      await delete(entry);
    }
  }

  /// Removes recordings not written to since [cutoff].
  Future<void> deleteBefore(DateTime cutoff) async {
    for (final entry in await list()) {
      if ((await entry.file.lastModified()).isBefore(cutoff)) {
        await delete(entry);
      }
    }
  }

  /// Drops the oldest recordings until a new full one fits.
  Future<void> makeRoom() async {
    final entries = await list();
    var total = entries.fold<int>(0, (sum, e) => sum + e.bytes);
    for (final entry in entries.reversed) {
      if (total <= maxTotalBytes - maxFileBytes) break;
      total -= entry.bytes;
      await delete(entry);
    }
  }
}

/// Appends the output of one session to its recording, a few seconds at a time.
/// Tokens and passwords are removed like in the other logs. Never throws.
class CastWriter {
  CastWriter({
    required this.store,
    required this.name,
    required this.size,
    required this.enabled,
    this.flushDelay = const Duration(seconds: 2),
  });

  /// Null when the log directory cannot be opened.
  final Future<CastStore?> Function() store;

  /// File name without `.cast`.
  final String name;

  /// Columns and rows of the terminal, for the header.
  final (int, int) Function() size;

  /// Whether terminal output is to be recorded at all.
  final bool Function() enabled;

  final Duration flushDelay;

  /// Writers with output that is not on disk yet.
  static final Set<CastWriter> _waiting = <CastWriter>{};

  static Future<void> flushAll() async {
    for (final writer in _waiting.toList()) {
      await writer.flush();
    }
  }

  final Stopwatch _clock = Stopwatch();
  final List<CastEvent> _pending = <CastEvent>[];
  int _pendingChars = 0;
  int _written = 0;
  bool _full = false;
  Timer? _timer;
  Future<void> _lock = Future<void>.value();

  void add(String data) {
    if (data.isEmpty || _full || !enabled()) return;
    if (!_clock.isRunning) _clock.start();
    _pending.add(CastEvent(_clock.elapsed, data));
    _pendingChars += data.length;
    _waiting.add(this);
    if (_pendingChars >= 32 * 1024) {
      unawaited(flush());
    } else {
      _timer ??= Timer(flushDelay, () => unawaited(flush()));
    }
  }

  Future<void> flush() => _lock = _lock.then((_) => _write());

  Future<void> _write() async {
    _timer?.cancel();
    _timer = null;
    final events = List<CastEvent>.of(_pending);
    _pending.clear();
    _pendingChars = 0;
    _waiting.remove(this);
    if (events.isEmpty || _full) return;
    try {
      final target = await store();
      if (target == null || !enabled()) return;
      final file = File('${target.directory.path}/$name.cast');
      final out = StringBuffer();
      // Deleted while the session is still open: start over, with a header.
      if (_written > 0 && !await file.exists()) _written = 0;
      if (_written == 0) {
        await target.directory.create(recursive: true);
        await target.makeRoom();
        final (width, height) = size();
        out.writeln(
          jsonEncode(<String, Object>{
            'version': 2,
            'width': width,
            'height': height,
          }),
        );
      }
      for (final event in events) {
        final seconds = event.at.inMicroseconds / 1000000;
        final line = jsonEncode(<Object>[
          seconds,
          'o',
          redactSecrets(event.data),
        ]);
        if (_written + out.length + line.length > target.maxFileBytes) {
          _full = true;
          out.writeln(
            jsonEncode(<Object>[seconds, 'o', '\r\n[recording is full]\r\n']),
          );
          break;
        }
        out.writeln(line);
      }
      final bytes = utf8.encode(out.toString());
      await file.writeAsBytes(bytes, mode: FileMode.append, flush: true);
      _written += bytes.length;
    } catch (_) {
      // A recording is extra; the terminal goes on without it.
    }
  }
}
