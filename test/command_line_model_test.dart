import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/command_line_model.dart';

void main() {
  late CommandLineModel model;

  setUp(() => model = CommandLineModel());

  LineEvent only(List<LineEvent> events) {
    expect(events.length, 1);
    return events.single;
  }

  test('plain typing and Enter', () {
    final e = only(model.feed('ls -l\r'));
    expect(e.kind, LineEventKind.enter);
    expect(e.text, 'ls -l');
    expect(e.uncertain, isFalse);
    expect(e.keys, '');
  });

  test('CRLF is one Enter', () {
    expect(model.feed('ls\r\n').length, 1);
  });

  test('moving the cursor back and inserting', () {
    model.feed('echo hllo');
    model.feed('\x1b[D\x1b[D\x1b[D');
    final e = only(model.feed('e\r'));
    expect(e.text, 'echo hello');
    expect(e.keys, '←×3');
    expect(e.uncertain, isFalse);
  });

  test('Home and Delete', () {
    model.feed('abc\x1b[H\x1b[3~');
    final e = only(model.feed('\r'));
    expect(e.text, 'bc');
    expect(e.keys, 'Home ⌦');
  });

  test('Home/End in the application and 1~/4~ forms', () {
    model.feed('abc\x1bOH');
    model.feed('X\x1b[4~Y');
    expect(only(model.feed('\r')).text, 'XabcY');
  });

  test('backspace in the middle of a line', () {
    model.feed('abcde\x1b[D\x1b[D\x1b[D\x7f\x7f');
    final e = only(model.feed('\r'));
    expect(e.text, 'cde');
    expect(e.keys, '←×3 ⌫×2');
  });

  test('kill and yank', () {
    model.feed('foo bar\x17');
    expect(model.text, 'foo ');
    model.feed('\x19');
    expect(model.text, 'foo bar');
    model.feed('\x01\x0b');
    expect(only(model.feed('\r')).text, '');
  });

  test('Ctrl+U kills before the cursor only', () {
    model.feed('abcd\x1b[D\x1b[D\x15');
    expect(only(model.feed('\r')).text, 'cd');
  });

  test('word moves: Ctrl+Left and Alt+B', () {
    model.feed('ab cd\x1b[1;5DX');
    expect(model.text, 'ab Xcd');
    model.reset();
    model.feed('ab cd\x1bbX');
    expect(model.text, 'ab Xcd');
  });

  test('history and completion make the line uncertain', () {
    final up = only(model.feed('\x1b[A\r'));
    expect(up.uncertain, isTrue);
    expect(up.text, '');
    expect(up.keys, '↑');
    final tab = only(model.feed('ls\t\r'));
    expect(tab.uncertain, isTrue);
    expect(tab.keys, '⇥');
  });

  test('bracketed paste keeps newlines inside the line', () {
    final e = only(model.feed('\x1b[200~a\nb\x1b[201~\r'));
    expect(e.text, 'a\nb');
  });

  test('an escape sequence split across chunks still works', () {
    model.feed('ab\x1b');
    model.feed('[D');
    final e = only(model.feed('X\r'));
    expect(e.text, 'aXb');
  });

  test('Ctrl+C ends the line without a command', () {
    final e = only(model.feed('ab\x03'));
    expect(e.kind, LineEventKind.interrupt);
    expect(model.isFresh, isTrue);
  });

  test('several lines in one chunk', () {
    final events = model.feed('ls\rpwd\r');
    expect(events.map((e) => e.text), ['ls', 'pwd']);
  });
}
