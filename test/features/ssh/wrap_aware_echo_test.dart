import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/wrap_aware_echo.dart';

void main() {
  test('inside a row an erase stays backspace-space-backspace', () {
    expect(eraseOneCell(5, 3, 80), '\b \b');
    expect(eraseOneCell(79, 0, 80), '\b \b');
  });

  test('column 0 of a continuation row moves up to the last column', () {
    expect(eraseOneCell(0, 2, 80), '\x1b[A\x1b[80G \x1b[80G');
  });

  test('column 0 of the top row cannot move up', () {
    expect(eraseOneCell(0, 0, 80), '\b \b');
  });

  test('plain text is written in one piece', () {
    final chunks = <String>[];
    writeWrapAwareEcho(
      'abc',
      cursorX: () => 0,
      cursorY: () => 0,
      columns: () => 10,
      write: chunks.add,
    );
    expect(chunks, ['abc']);
  });

  test('every erase group sees the cursor left by the previous one', () {
    // A fake screen: width 4, cursor starts at row 1, column 2.
    var x = 2;
    var y = 1;
    final chunks = <String>[];
    void write(String chunk) {
      chunks.add(chunk);
      if (chunk == '\b \b') {
        x -= 1;
      } else if (chunk.startsWith('\x1b[A')) {
        y -= 1;
        x = 3;
      }
    }

    writeWrapAwareEcho(
      '\b \b' * 4,
      cursorX: () => x,
      cursorY: () => y,
      columns: () => 4,
      write: write,
    );
    expect(chunks, [
      '\b \b',
      '\b \b',
      '\x1b[A\x1b[4G \x1b[4G',
      '\b \b',
    ]);
  });

  test('onErase reports position, form used and position afterwards', () {
    var x = 0;
    var y = 2;
    final seen = <String>[];
    writeWrapAwareEcho(
      '\b \b',
      cursorX: () => x,
      cursorY: () => y,
      columns: () => 35,
      write: (chunk) {
        y -= 1;
        x = 34;
      },
      onErase: (bx, by, cols, up, ax, ay) =>
          seen.add('$bx,$by,$cols,$up,$ax,$ay'),
    );
    expect(seen, ['0,2,35,true,34,1']);
  });

  test('text around erase groups keeps its order', () {
    final chunks = <String>[];
    writeWrapAwareEcho(
      'a\b \bb',
      cursorX: () => 3,
      cursorY: () => 0,
      columns: () => 80,
      write: chunks.add,
    );
    expect(chunks, ['a', '\b \b', 'b']);
  });
}
