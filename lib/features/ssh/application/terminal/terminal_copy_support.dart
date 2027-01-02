import 'package:xterm2/xterm.dart' show Buffer, CellOffset;

/// Largest text put on the system clipboard by "copy all" (characters).
const int kClipboardMaxChars = 400000;

/// Lines shown in the "select text" page; the page can still copy everything.
const int kTextViewMaxLines = 3000;

/// The tail of a text, plus what was left out at the front.
class TailClip {
  const TailClip({
    required this.text,
    required this.truncated,
    required this.omittedLines,
    required this.totalLines,
  });

  final String text;
  final bool truncated;
  final int omittedLines;
  final int totalLines;
}

/// Keeps the end of [text]: at most [maxLines] lines and at most [maxChars]
/// characters. When the character limit applies, the cut moves forward to a
/// line start unless the last line alone is longer than the limit.
TailClip tailClip(String text, {int? maxLines, int? maxChars}) {
  final totalLines = text.isEmpty ? 0 : '\n'.allMatches(text).length + 1;
  var start = 0;
  if (maxLines != null && maxLines > 0 && totalLines > maxLines) {
    var skip = totalLines - maxLines;
    var index = -1;
    while (skip > 0) {
      index = text.indexOf('\n', index + 1);
      skip--;
    }
    start = index + 1;
  }
  if (maxChars != null && maxChars > 0 && text.length - start > maxChars) {
    var cut = text.length - maxChars;
    final newline = text.indexOf('\n', cut);
    if (newline != -1 && newline + 1 < text.length) {
      start = newline + 1;
    } else {
      // Do not split a surrogate pair.
      if (cut < text.length && (text.codeUnitAt(cut) & 0xFC00) == 0xDC00) {
        cut++;
      }
      start = cut;
    }
  }
  final kept = start == 0 ? text : text.substring(start);
  final keptLines = kept.isEmpty ? 0 : '\n'.allMatches(kept).length + 1;
  return TailClip(
    text: kept,
    truncated: start > 0,
    omittedLines: totalLines - keptLines,
    totalLines: totalLines,
  );
}

/// Everything the terminal buffer holds (scrollback and screen), without the
/// blank lines at the end.
String fullBufferText(Buffer buffer) => buffer.getText().trimRight();

/// First and last cell for "select all" over the whole buffer.
(CellOffset, CellOffset) selectAllRange(Buffer buffer) {
  final lastLine = buffer.height > 0 ? buffer.height - 1 : 0;
  return (CellOffset(0, 0), CellOffset(buffer.viewWidth, lastLine));
}
