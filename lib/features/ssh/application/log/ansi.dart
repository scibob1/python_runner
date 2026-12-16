/// Removes terminal control sequences from [text] so it can be stored or
/// shown as plain text: colors and cursor moves, OSC titles, bells, and the
/// carriage-return rewrites that progress bars use.
library;

final RegExp _ansiPattern = RegExp(
  r'\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])',
);

String stripAnsi(String text) {
  final cleaned = text
      .replaceAll(_ansiPattern, '')
      .replaceAll('\x07', '')
      .replaceAll('\r\n', '\n');
  if (!cleaned.contains('\r')) return cleaned;
  return cleaned.split('\n').map((line) {
    final index = line.lastIndexOf('\r');
    return index < 0 ? line : line.substring(index + 1);
  }).join('\n');
}

/// Control characters other than tab and newline (backspace, DEL, ...).
final RegExp _leftoverControls = RegExp(r'[\x00-\x08\x0b-\x1f\x7f]');

/// [stripAnsi], then what a shell's line redraw leaves behind: a backspace
/// moves the cursor left (later text overwrites what was there, so `"\b \b"`
/// erases a character) and every other control character is dropped. A block
/// that only holds such redraws becomes empty text.
String plainText(String text) {
  final cleaned = stripAnsi(text);
  if (!_leftoverControls.hasMatch(cleaned)) return cleaned;
  final lines = <List<int>>[<int>[]];
  var column = 0;
  for (final rune in cleaned.runes) {
    if (rune == 0x0a) {
      lines.add(<int>[]);
      column = 0;
    } else if (rune == 0x08) {
      if (column > 0) column--;
    } else if (rune == 0x09 || (rune >= 0x20 && rune != 0x7f)) {
      final line = lines.last;
      if (column < line.length) {
        line[column] = rune;
      } else {
        line.add(rune);
      }
      column++;
    }
  }
  return lines.map((line) => String.fromCharCodes(line).trimRight()).join('\n');
}
