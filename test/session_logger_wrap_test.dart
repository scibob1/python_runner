import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/log_record.dart';
import 'package:python_runner/features/ssh/application/log/session_logger.dart';

void main() {
  late List<LogRecord> records;

  SessionLogger make({int columns = 10}) {
    records = <LogRecord>[];
    return SessionLogger(
      sessionId: 'pty-1',
      sink: (channel, record) => records.add(record),
      flushDelay: const Duration(days: 1),
      typingHold: const Duration(hours: 1),
      columns: () => columns,
    );
  }

  group('withoutLeadingEcho', () {
    test('drops the command alone or after the prompt', () {
      expect(withoutLeadingEcho('ls\nout\n', 'ls'), 'out\n');
      expect(withoutLeadingEcho('\$ ls\nout\n', 'ls', prompt: '\$ '), 'out\n');
      expect(withoutLeadingEcho('me@h:~# ls\nout\n', 'ls'), 'out\n');
    });

    test('keeps output that only ends the same way', () {
      expect(withoutLeadingEcho('/home/pwd\n', 'pwd'), '/home/pwd\n');
      expect(withoutLeadingEcho('bin  ls\n', 'ls'), 'bin  ls\n');
      expect(
        withoutLeadingEcho('other \$ ls\n', 'ls', prompt: '\$ '),
        'other \$ ls\n',
      );
    });

    test('a block that is only the echo becomes empty', () {
      expect(withoutLeadingEcho('\$ ls', 'ls', prompt: '\$ '), '');
    });
  });

  group('SessionLogger with a window width', () {
    test('a pasted command whose wrapped echo arrives later', () {
      final logger = make();
      logger.feedInput('abcdefghijkl\r');
      logger.output('\$ abcdefgh \rijkl\r\n');
      logger.output('out1\r\nout2\r\n');
      logger.flushOutput();
      expect(records.map((r) => r.k), ['cmd', 'out']);
      expect(records.first.s, 'abcdefghijkl');
      expect(records.last.d, 'out1\nout2');
    });

    test('a command typed by hand is not stripped twice', () {
      final logger = make();
      logger.output('\$ ');
      logger.feedInput('ls');
      logger.output('ls');
      logger.feedInput('\r');
      logger.output('\r\n/home/ls\r\n');
      logger.flushOutput();
      expect(records.map((r) => r.k), ['cmd', 'out']);
      expect(records.last.d, '/home/ls');
    });

    test('a wrapped command being typed is logged once', () {
      final logger = make();
      logger.output('\$ ');
      logger.feedInput('abcdefghijkl');
      logger.output('abcdefgh \rijkl');
      logger.feedInput('\r');
      expect(records.map((r) => r.k), ['cmd']);
      expect(records.single.s, 'abcdefghijkl');
    });
  });
}
