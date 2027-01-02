import 'dart:collection';

class OutputSlice {
  const OutputSlice({
    required this.text,
    required this.next,
    required this.dropped,
  });

  final String text;

  /// Cursor to pass to the next read.
  final int next;

  /// True when output before the requested cursor was already discarded.
  final bool dropped;
}

/// The most recent plain-text output of a session, addressed by a cursor that
/// only grows. Lets an AI read "what is new since last time".
///
/// Kept in pieces: a full ring that was one string had to be copied whole for
/// every piece of output.
class OutputRing {
  OutputRing({this.capacity = 200000, this.chunkSize = 4096});

  final int capacity;

  /// Small appends are collected until they make a piece of this size.
  final int chunkSize;

  final ListQueue<String> _chunks = ListQueue<String>();
  final StringBuffer _tail = StringBuffer();

  /// Characters at the front of the oldest piece that are already discarded.
  int _head = 0;
  int _length = 0;
  int _start = 0;

  /// Cursor just after the newest character.
  int get end => _start + _length;

  void append(String text) {
    if (text.isEmpty) return;
    _tail.write(text);
    _length += text.length;
    if (_tail.length >= chunkSize) _seal();
    while (_length > capacity) {
      if (_chunks.isEmpty) _seal();
      final available = _chunks.first.length - _head;
      var cut = _length - capacity;
      if (cut >= available) {
        cut = available;
        _chunks.removeFirst();
        _head = 0;
      } else {
        _head += cut;
      }
      _length -= cut;
      _start += cut;
    }
  }

  void _seal() {
    _chunks.add(_tail.toString());
    _tail.clear();
  }

  OutputSlice read(int from, {int maxChars = 20000}) {
    var offset = from;
    var dropped = false;
    if (offset < _start) {
      offset = _start;
      dropped = true;
    }
    if (offset > end) offset = end;
    final begin = offset - _start;
    final stop = begin + maxChars < _length ? begin + maxChars : _length;
    if (_tail.isNotEmpty) _seal();
    final out = StringBuffer();
    var skip = _head + begin;
    var want = stop - begin;
    for (final chunk in _chunks) {
      if (want <= 0) break;
      if (skip >= chunk.length) {
        skip -= chunk.length;
        continue;
      }
      final take = want < chunk.length - skip ? want : chunk.length - skip;
      out.write(chunk.substring(skip, skip + take));
      want -= take;
      skip = 0;
    }
    return OutputSlice(
      text: out.toString(),
      next: _start + stop,
      dropped: dropped,
    );
  }
}
