/// A tiny line renderer for terminal output: what one screen line looks like
/// after the cursor moves and edits a shell's line editor sends are applied
/// (`\b`, `\r`, and the CSI forms C, D, G, K, P, @ and X). Everything else
/// (colors, titles, vertical moves, screen clears) is ignored.
///
/// Unlike a real terminal it has no width: lines never wrap. It exists to
/// recover the command line a shell shows, for the terminal log.
library;

List<String> renderScreenLines(String raw) {
  final lines = <List<int>>[<int>[]];
  var col = 0;
  final r = raw.runes.toList();
  var i = 0;

  void put(int ch) {
    final line = lines.last;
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
        final line = lines.last;
        if (fin == 0x43) {
          col += count;
        } else if (fin == 0x44) {
          col = col - count < 0 ? 0 : col - count;
        } else if (fin == 0x47) {
          col = count - 1;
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
      lines.add(<int>[]);
      col = 0;
    } else if (c == 0x08) {
      if (col > 0) col--;
    } else if (c == 0x09) {
      do {
        put(0x20);
      } while (col % 8 != 0);
    } else if (c >= 0x20 && c != 0x7f) {
      put(c);
    }
  }
  return lines.map(String.fromCharCodes).toList();
}
