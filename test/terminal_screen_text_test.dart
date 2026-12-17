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
}
