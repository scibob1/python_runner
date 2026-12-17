/// Follows what a shell's line editor does with the keys sent to it, so the
/// command line that is really executed can be written to the log.
///
/// It knows the usual readline/mksh editing keys: typing, Backspace, Delete,
/// Left/Right, Home/End, Ctrl+Left/Right, Ctrl+A/E/B/F/D/K/U/W/Y/T, Alt+B/F/D/
/// Backspace and bracketed paste. Keys whose result depends on the shell
/// (history, completion, search, ...) make the line [LineEvent.uncertain]: the
/// model cannot know the text then and the caller has to read it off the screen.
library;

enum LineEventKind { enter, interrupt }

class LineEvent {
  const LineEvent(
    this.kind, {
    this.text = '',
    this.uncertain = false,
    this.keys = '',
  });

  final LineEventKind kind;

  /// The line as the model has it when Enter was pressed.
  final String text;

  /// A key was used whose effect the model cannot follow.
  final bool uncertain;

  /// Editing keys used on the line, as symbols (`←×3 ⌫×2`), without typed text.
  final String keys;
}

class CommandLineModel {
  final List<int> _buf = <int>[];
  int _cursor = 0;
  List<int> _killed = <int>[];
  bool _uncertain = false;
  bool _pasting = false;
  List<int> _carry = <int>[];
  final List<String> _trace = <String>[];

  String get text => String.fromCharCodes(_buf);

  /// Nothing typed, no editing key used yet on this line.
  bool get isFresh => _buf.isEmpty && _trace.isEmpty && !_uncertain;

  void reset() {
    _buf.clear();
    _cursor = 0;
    _uncertain = false;
    _pasting = false;
    _carry = <int>[];
    _trace.clear();
  }

  String _keys() {
    final parts = <String>[];
    var i = 0;
    while (i < _trace.length) {
      var j = i;
      while (j < _trace.length && _trace[j] == _trace[i]) {
        j++;
      }
      final n = j - i;
      parts.add(n > 1 ? '${_trace[i]}×$n' : _trace[i]);
      i = j;
    }
    return parts.join(' ');
  }

  void _unknown(String symbol) {
    _uncertain = true;
    _trace.add(symbol);
  }

  void _insert(int c) {
    _buf.insert(_cursor, c);
    _cursor++;
  }

  void _backspace() {
    if (_cursor > 0) {
      _buf.removeAt(_cursor - 1);
      _cursor--;
    }
  }

  void _deleteForward() {
    if (_cursor < _buf.length) _buf.removeAt(_cursor);
  }

  void _kill(int from, int to) {
    if (to <= from) return;
    _killed = _buf.sublist(from, to);
    _buf.removeRange(from, to);
    _cursor = from;
  }

  static bool _isWord(int c) =>
      (c >= 0x30 && c <= 0x39) ||
      (c >= 0x41 && c <= 0x5a) ||
      (c >= 0x61 && c <= 0x7a) ||
      c > 0x7f;

  int _wordLeftPos() {
    var pos = _cursor;
    while (pos > 0 && !_isWord(_buf[pos - 1])) {
      pos--;
    }
    while (pos > 0 && _isWord(_buf[pos - 1])) {
      pos--;
    }
    return pos;
  }

  int _wordRightPos() {
    var pos = _cursor;
    while (pos < _buf.length && !_isWord(_buf[pos])) {
      pos++;
    }
    while (pos < _buf.length && _isWord(_buf[pos])) {
      pos++;
    }
    return pos;
  }

  int _spaceWordLeftPos() {
    var pos = _cursor;
    while (pos > 0 && _buf[pos - 1] == 0x20) {
      pos--;
    }
    while (pos > 0 && _buf[pos - 1] != 0x20) {
      pos--;
    }
    return pos;
  }

  void _transpose() {
    if (_buf.length < 2 || _cursor == 0) return;
    if (_cursor == _buf.length) _cursor--;
    final t = _buf[_cursor - 1];
    _buf[_cursor - 1] = _buf[_cursor];
    _buf[_cursor] = t;
    _cursor++;
  }

  void _csi(String params, int fin, void Function(LineEvent) emit) {
    final nums = params.split(';');
    final first = int.tryParse(nums.first) ?? 0;
    final mod = nums.length > 1 ? (int.tryParse(nums[1]) ?? 1) : 1;
    final byWord = mod == 5 || mod == 3;
    if (fin == 0x41) {
      _unknown('↑');
    } else if (fin == 0x42) {
      _unknown('↓');
    } else if (fin == 0x43) {
      _trace.add(byWord ? '^→' : '→');
      _cursor = byWord
          ? _wordRightPos()
          : (_cursor < _buf.length ? _cursor + 1 : _cursor);
    } else if (fin == 0x44) {
      _trace.add(byWord ? '^←' : '←');
      _cursor =
          byWord ? _wordLeftPos() : (_cursor > 0 ? _cursor - 1 : _cursor);
    } else if (fin == 0x48) {
      _trace.add('Home');
      _cursor = 0;
    } else if (fin == 0x46) {
      _trace.add('End');
      _cursor = _buf.length;
    } else if (fin == 0x5a) {
      _unknown('⇤');
    } else if (fin == 0x7e) {
      if (first == 1 || first == 7) {
        _trace.add('Home');
        _cursor = 0;
      } else if (first == 4 || first == 8) {
        _trace.add('End');
        _cursor = _buf.length;
      } else if (first == 3) {
        _trace.add('⌦');
        _deleteForward();
      } else if (first == 200) {
        _pasting = true;
      } else if (first == 201) {
        _pasting = false;
      }
    }
  }

  void _ss3(int fin) {
    if (fin == 0x41) {
      _unknown('↑');
    } else if (fin == 0x42) {
      _unknown('↓');
    } else if (fin == 0x43) {
      _trace.add('→');
      if (_cursor < _buf.length) _cursor++;
    } else if (fin == 0x44) {
      _trace.add('←');
      if (_cursor > 0) _cursor--;
    } else if (fin == 0x48) {
      _trace.add('Home');
      _cursor = 0;
    } else if (fin == 0x46) {
      _trace.add('End');
      _cursor = _buf.length;
    }
  }

  void _meta(int c) {
    if (c == 0x62) {
      _trace.add('^←');
      _cursor = _wordLeftPos();
    } else if (c == 0x66) {
      _trace.add('^→');
      _cursor = _wordRightPos();
    } else if (c == 0x64) {
      _trace.add('⎋d');
      _kill(_cursor, _wordRightPos());
    } else if (c == 0x7f || c == 0x08) {
      _trace.add('⎋⌫');
      _kill(_wordLeftPos(), _cursor);
    } else {
      _unknown('⎋${String.fromCharCode(c)}');
    }
  }

  /// Applies [data] (what the terminal sent to the shell) and returns the lines
  /// finished by it, in order.
  List<LineEvent> feed(String data) {
    final events = <LineEvent>[];
    final r = <int>[..._carry, ...data.runes];
    _carry = <int>[];
    var i = 0;
    while (i < r.length) {
      final c = r[i];
      i++;
      if (_pasting && c != 0x1b) {
        if (c == 0x0d) {
          if (i < r.length && r[i] == 0x0a) i++;
          _insert(0x0a);
        } else if (c >= 0x20 && c != 0x7f || c == 0x09 || c == 0x0a) {
          _insert(c);
        }
        continue;
      }
      if (c == 0x1b) {
        final start = i - 1;
        if (i >= r.length) {
          _carry = r.sublist(start);
          break;
        }
        final n = r[i];
        if (n == 0x5b) {
          var j = i + 1;
          while (j < r.length && r[j] >= 0x30 && r[j] <= 0x3f) {
            j++;
          }
          final paramEnd = j;
          while (j < r.length && r[j] >= 0x20 && r[j] <= 0x2f) {
            j++;
          }
          if (j >= r.length) {
            _carry = r.sublist(start);
            break;
          }
          final params = String.fromCharCodes(r.sublist(i + 1, paramEnd));
          final fin = r[j];
          i = j + 1;
          _csi(params, fin, events.add);
        } else if (n == 0x4f) {
          if (i + 1 >= r.length) {
            _carry = r.sublist(start);
            break;
          }
          final fin = r[i + 1];
          i += 2;
          _ss3(fin);
        } else {
          i++;
          _meta(n);
        }
        continue;
      }
      if (c == 0x0d || c == 0x0a) {
        if (c == 0x0d && i < r.length && r[i] == 0x0a) i++;
        events.add(
          LineEvent(
            LineEventKind.enter,
            text: text,
            uncertain: _uncertain,
            keys: _keys(),
          ),
        );
        reset();
      } else if (c == 0x03) {
        events.add(const LineEvent(LineEventKind.interrupt));
        reset();
      } else if (c == 0x7f || c == 0x08) {
        _trace.add('⌫');
        _backspace();
      } else if (c == 0x01) {
        _trace.add('^A');
        _cursor = 0;
      } else if (c == 0x05) {
        _trace.add('^E');
        _cursor = _buf.length;
      } else if (c == 0x02) {
        _trace.add('←');
        if (_cursor > 0) _cursor--;
      } else if (c == 0x06) {
        _trace.add('→');
        if (_cursor < _buf.length) _cursor++;
      } else if (c == 0x04) {
        if (_buf.isNotEmpty) {
          _trace.add('⌦');
          _deleteForward();
        }
      } else if (c == 0x0b) {
        _trace.add('^K');
        _kill(_cursor, _buf.length);
      } else if (c == 0x15) {
        _trace.add('^U');
        _kill(0, _cursor);
      } else if (c == 0x17) {
        _trace.add('^W');
        _kill(_spaceWordLeftPos(), _cursor);
      } else if (c == 0x19) {
        _trace.add('^Y');
        for (final k in List<int>.of(_killed)) {
          _insert(k);
        }
      } else if (c == 0x14) {
        _trace.add('^T');
        _transpose();
      } else if (c == 0x09) {
        _unknown('⇥');
      } else if (c == 0x10 ||
          c == 0x0e ||
          c == 0x12 ||
          c == 0x16 ||
          c == 0x18 ||
          c == 0x1f) {
        _unknown('^${String.fromCharCode(c + 0x40)}');
      } else if (c >= 0x20) {
        _insert(c);
      }
    }
    return events;
  }
}
