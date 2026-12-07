/// The sequence a line editor without a pseudo terminal echoes to erase one
/// character cell.
const String _eraseCell = '\b \b';

/// What to write to erase the cell before the cursor.
///
/// Inside a row this is the usual backspace-space-backspace. At column 0 of a
/// continuation row a plain backspace does not reliably move to the row above
/// (the screen stopped following the deletion there), so the cursor is moved up
/// to the last column explicitly, the same way a remote readline does it.
String eraseOneCell(int cursorX, int cursorY, int columns) {
  if (cursorX == 0 && cursorY > 0 && columns > 0) {
    return '\x1b[A\x1b[${columns}G \x1b[${columns}G';
  }
  return _eraseCell;
}

/// Writes [text] through [write], replacing every erase-one-cell group by
/// [eraseOneCell] for the cursor position at that moment. [write] must apply
/// the chunk to the screen before returning, so the next group sees the
/// moved cursor. [onErase] is told, after each erase, where the cursor was,
/// whether the cursor-up form was used and where the cursor is now (used for
/// diagnostics only).
void writeWrapAwareEcho(
  String text, {
  required int Function() cursorX,
  required int Function() cursorY,
  required int Function() columns,
  required void Function(String chunk) write,
  void Function(int x, int y, int columns, bool up, int afterX, int afterY)?
      onErase,
}) {
  var start = 0;
  while (true) {
    final index = text.indexOf(_eraseCell, start);
    if (index < 0) break;
    if (index > start) write(text.substring(start, index));
    final x = cursorX();
    final y = cursorY();
    final width = columns();
    final chunk = eraseOneCell(x, y, width);
    write(chunk);
    onErase?.call(x, y, width, chunk != _eraseCell, cursorX(), cursorY());
    start = index + _eraseCell.length;
  }
  if (start < text.length) write(text.substring(start));
}
