/// A tiny screen renderer for terminal output: what the lines look like after
/// the cursor moves and edits a shell's line editor sends are applied (`\b`,
/// `\r`, automatic wrapping at the window width, and the CSI forms C, D, G, K,
/// P, @ and X). Everything else (colors, titles, vertical moves, screen
/// clears) is ignored.
///
/// It recovers the command line a shell shows, and the plain text of output
/// that rewrites itself, for the terminal log.
library;

import 'ansi.dart';

/// Output that needs the renderer: a carriage return that is not part of a
/// line end, a backspace, or a cursor / erase / insert / delete sequence.
final RegExp _needsScreen = RegExp(r'\r(?!\n)|\x08|\x1b\[[0-9;?]*[CDGKP@X]');

/// The text of [raw] for the log. Output without cursor tricks is just stripped
/// of its control sequences ([plainText]); anything else is rendered as a
/// screen of [columns] columns (0 means no wrapping) and the wrapped rows are
/// joined into the lines the shell meant.
String terminalText(String raw, {int columns = 0}) {
  if (!_needsScreen.hasMatch(raw)) return plainText(raw);
  return renderScreenLines(raw, columns: columns)
      .map((line) => line.trimRight())
      .join('\n');
}

/// The lines [raw] leaves on a screen that is [columns] wide (0: unlimited).
/// A row that continues the one above because the text ran past the right edge
/// is joined to it, so a long command is one line.
List<String> renderScreenLines(String raw, {int columns = 0}) {
  final rows = <List<int>>[<int>[]];
  final wrapped = <bool>[false];
  var col = 0;
  final r = raw.runes.toList();
  var i = 0;

  void put(int ch) {
    if (columns > 0 && col >= columns) {
      rows.add(<int>[]);
      wrapped.add(true);
      col = 0;
    }
    final line = rows.last;
    while (line.length < col) {
      line.add(0x20);
    }
    if (col < line.length) {
      line[col] = ch;
    } else {
      line.add(ch);
    }
    col++;
  }

  void clampColumn() {
    if (columns > 0 && col > columns - 1) col = columns - 1;
  }

  while (i < r.length) {
    final c = r[i];
    i++;
    if (c == 0x1b) {
      if (i >= r.length) break;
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
        if (j >= r.length) break;
        final params = String.fromCharCodes(r.sublist(i + 1, paramEnd));
        final fin = r[j];
        i = j + 1;
        final first = int.tryParse(params.split(';').first) ?? 0;
        final count = first > 0 ? first : 1;
        final line = rows.last;
        if (fin == 0x43) {
          col += count;
          clampColumn();
        } else if (fin == 0x44) {
          col = col - count < 0 ? 0 : col - count;
        } else if (fin == 0x47) {
          col = count - 1;
          clampColumn();
        } else if (fin == 0x4b) {
          if (first == 0) {
            if (col < line.length) line.removeRange(col, line.length);
          } else if (first == 1) {
            for (var k = 0; k < line.length && k <= col; k++) {
              line[k] = 0x20;
            }
          } else {
            line.clear();
          }
        } else if (fin == 0x50) {
          if (col < line.length) {
            final end = col + count > line.length ? line.length : col + count;
            line.removeRange(col, end);
          }
        } else if (fin == 0x40) {
          while (line.length < col) {
            line.add(0x20);
          }
          line.insertAll(col, List<int>.filled(count, 0x20));
        } else if (fin == 0x58) {
          for (var k = col; k < col + count && k < line.length; k++) {
            line[k] = 0x20;
          }
        }
      } else if (n == 0x5d) {
        var j = i + 1;
        while (j < r.length) {
          if (r[j] == 0x07) {
            j++;
            break;
          }
          if (r[j] == 0x1b && j + 1 < r.length && r[j + 1] == 0x5c) {
            j += 2;
            break;
          }
          j++;
        }
        i = j;
      } else if (n == 0x28 || n == 0x29) {
        i += 2;
      } else {
        i++;
      }
      continue;
    }
    if (c == 0x0d) {
      col = 0;
    } else if (c == 0x0a) {
      rows.add(<int>[]);
      wrapped.add(false);
      col = 0;
    } else if (c == 0x08) {
      if (col > 0) col--;
    } else if (c == 0x09 || (c >= 0x20 && c != 0x7f)) {
      put(c);
    }
  }

  final lines = <String>[];
  for (var k = 0; k < rows.length; k++) {
    final text = String.fromCharCodes(rows[k]);
    if (wrapped[k] && lines.isNotEmpty) {
      lines[lines.length - 1] = lines.last + text;
    } else {
      lines.add(text);
    }
  }
  return lines;
}
