import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/terminal_copy_support.dart';
import 'package:xterm2/xterm.dart' show Terminal;

void main() {
  group('tailClip', () {
    test('short text is returned unchanged', () {
      final clip = tailClip('a\nb\nc', maxLines: 10, maxChars: 100);
      expect(clip.text, 'a\nb\nc');
      expect(clip.truncated, isFalse);
      expect(clip.omittedLines, 0);
      expect(clip.totalLines, 3);
    });

    test('empty text has zero lines', () {
      final clip = tailClip('', maxLines: 3, maxChars: 10);
      expect(clip.text, '');
      expect(clip.truncated, isFalse);
      expect(clip.totalLines, 0);
    });

    test('keeps the last maxLines lines', () {
      final text = List.generate(10, (i) => 'l$i').join('\n');
      final clip = tailClip(text, maxLines: 3);
      expect(clip.text, 'l7\nl8\nl9');
      expect(clip.truncated, isTrue);
      expect(clip.omittedLines, 7);
      expect(clip.totalLines, 10);
    });

    test('char limit cuts at a line start', () {
      final text = List.generate(10, (i) => 'line$i').join('\n');
      final clip = tailClip(text, maxChars: 14);
      expect(clip.text, 'line8\nline9');
      expect(clip.text.length <= 14, isTrue);
      expect(clip.truncated, isTrue);
      expect(clip.omittedLines, 8);
    });

    test('a single huge last line is cut by characters', () {
      final clip = tailClip('x' * 100, maxChars: 40);
      expect(clip.text, 'x' * 40);
      expect(clip.truncated, isTrue);
      expect(clip.omittedLines, 0);
    });

    test('does not split a surrogate pair', () {
      final clip = tailClip('😀' * 10, maxChars: 5);
      expect(clip.text.runes.every((r) => r == 0x1F600), isTrue);
      expect(clip.text.length <= 5, isTrue);
    });

    test('line and char limits combine', () {
      final text = List.generate(100, (i) => 'row$i').join('\n');
      final clip = tailClip(text, maxLines: 50, maxChars: 30);
      expect(clip.text.length <= 30, isTrue);
      expect(clip.text.endsWith('row99'), isTrue);
      expect(clip.totalLines, 100);
    });
  });

  group('buffer helpers', () {
    test('fullBufferText returns text without trailing blank lines', () {
      final terminal = Terminal(maxLines: 100);
      terminal.write('hello\r\nworld\r\n');
      expect(fullBufferText(terminal.buffer), 'hello\nworld');
    });

    test('selectAllRange spans the whole buffer', () {
      final terminal = Terminal(maxLines: 100);
      terminal.write('hello\r\nworld\r\n');
      final range = selectAllRange(terminal.buffer);
      expect(range.$1.x, 0);
      expect(range.$1.y, 0);
      expect(range.$2.x, terminal.buffer.viewWidth);
      expect(range.$2.y, terminal.buffer.height - 1);
    });
  });
}
