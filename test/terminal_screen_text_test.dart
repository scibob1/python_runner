import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/terminal_screen_text.dart';

void main() {
  test('lines and carriage return overwrite', () {
    expect(renderScreenLines('abc\r\nd'), ['abc', 'd']);
    expect(renderScreenLines('abc\rX'), ['Xbc']);
  });

  test('cursor left then insert and delete characters', () {
    expect(renderScreenLines('abcd\x1b[2D\x1b[1@X'), ['abXcd']);
    expect(renderScreenLines('abcd\x1b[2D\x1b[1P'), ['abd']);
    expect(renderScreenLines('abcd\x1b[2D\x1b[K'), ['ab']);
  });

  test('backspace-space-backspace erases', () {
    expect(renderScreenLines('\$ abc\b \b').single.trimRight(), '\$ ab');
  });

  test('titles and mode switches are ignored', () {
    expect(renderScreenLines('\x1b]0;t\x07hi'), ['hi']);
    expect(renderScreenLines('\$ ls -x\x1b[?2004h'), ['\$ ls -x']);
  });

  test('the prompt keeps its trailing space', () {
    expect(renderScreenLines('out\r\nme@h:~\$ ').last, 'me@h:~\$ ');
  });

  group('wrapping', () {
    test('a long line wrapped with space and carriage return stays one line', () {
      // What readline sends when the text reaches the right edge.
      expect(
        renderScreenLines('\$ abcdefgh \rijkl', columns: 10),
        ['\$ abcdefghijkl'],
      );
    });

    test('without a width the carriage return overwrites the start', () {
      expect(renderScreenLines('\$ abcdefgh \rijkl'), ['ijklcdefgh ']);
    });

    test('a real new line is not joined', () {
      expect(
        renderScreenLines('abcdefghij\r\nk', columns: 10),
        ['abcdefghij', 'k'],
      );
    });

    test('text that runs past the edge continues on the next row', () {
      expect(renderScreenLines('abcdefghijkl', columns: 10), ['abcdefghijkl']);
    });
  });

  group('terminalText', () {
    test('output without cursor tricks is plain text', () {
      expect(terminalText('\x1b[31mred\x1b[0m\r\nok\r\n'), 'red\nok\n');
    });

    test('a rewritten line is what the screen shows', () {
      expect(terminalText('abc\rX'), 'Xbc');
      expect(terminalText('50%\r100%\r\ndone\r\n'), '100%\ndone\n');
    });

    test('a wrapped echo is one line', () {
      expect(
        terminalText('\$ abcdefgh \rijkl\r\nout\r\n', columns: 10),
        '\$ abcdefghijkl\nout\n',
      );
    });

    test('redraw-only output is empty', () {
      expect(terminalText('\x1b[D\x08\x08').trim(), isEmpty);
    });
  });
}
