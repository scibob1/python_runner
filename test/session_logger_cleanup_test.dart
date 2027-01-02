import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/ansi.dart';
import 'package:python_runner/features/ssh/application/log/log_record.dart';
import 'package:python_runner/features/ssh/application/log/session_logger.dart';

void main() {
  group('plainText', () {
    test('keeps what stripAnsi keeps when there are no controls', () {
      expect(plainText('\x1b[31mred\x1b[0m\nok\n'), 'red\nok\n');
    });

    test('backspace moves left and later text overwrites', () {
      expect(plainText('ab\b\bcd'), 'cd');
      expect(plainText('a\b \bb'), 'b');
      expect(plainText('abc\b'), 'abc');
    });

    test('a block of only redraw controls is empty', () {
      expect(plainText('\x08\x08\x1b[D\x08\x7f').trim(), isEmpty);
    });

    test('other control characters are dropped, tab and newline stay', () {
      expect(plainText('a\x01b\x1fc\td\ne'), 'abc\td\ne');
    });
  });

  group('SessionLogger cleanup', () {
    late List<LogRecord> records;
    late SessionLogger logger;

    setUp(() {
      records = <LogRecord>[];
      logger = SessionLogger(
        sessionId: 'ssh-1',
        sink: (channel, record) => records.add(record),
        flushDelay: const Duration(days: 1),
      );
    });

    test('redraw-only output leaves no empty record', () {
      logger.output('\x1b[D\x08\x1b[D\x08\x08');
      logger.flushOutput();
      expect(records, isEmpty);
    });

    test('real output after a redraw is kept without the controls', () {
      logger.output('\x08\x08done\r\n');
      logger.flushOutput();
      expect(records.single.d, 'done');
    });
  });
}
