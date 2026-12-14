import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/log_record.dart';
import 'package:python_runner/features/ssh/application/log/session_logger.dart';

void main() {
  group('withoutEcho', () {
    test('cuts the prompt and typed text when they end the output', () {
      expect(withoutEcho('done\n~ # ls -la', 'ls -la'), 'done\n');
    });

    test('a long command stays one line, so it is cut as one', () {
      final command = 'echo ${'x' * 200}';
      expect(withoutEcho('~ # $command', command), '');
    });

    test('ignores trailing carriage returns and spaces', () {
      expect(withoutEcho('out\r\n~ # ls\r', 'ls'), 'out\r\n');
    });

    test('leaves the text alone when it does not end with the command', () {
      expect(withoutEcho('~ # ls\nfile.txt', 'ls'), '~ # ls\nfile.txt');
      expect(withoutEcho('hello', 'echo hello'), 'hello');
    });

    test('an empty command cuts nothing', () {
      expect(withoutEcho('~ # ', ''), '~ # ');
    });
  });

  group('SessionLogger', () {
    late List<LogRecord> records;
    late SessionLogger logger;

    setUp(() {
      records = <LogRecord>[];
      logger = SessionLogger(
        sessionId: 't',
        sink: (channel, record) => records.add(record),
        flushDelay: const Duration(hours: 1),
      );
    });

    test('a command echoed by the shell is logged once', () {
      logger.output('\x1b[?2004h~ # ls -la');
      logger.input('ls -la');
      logger.output('total 0\r\n~ # ');
      logger.flushOutput();
      expect(records.map((r) => r.k), ['cmd', 'out']);
      expect(records.first.s, 'ls -la');
      expect(records.last.d, contains('total 0'));
      expect(records.last.d, isNot(contains('ls -la')));
    });

    test('output before the echo is still logged', () {
      logger.output('previous result\r\n~ # pwd');
      logger.input('pwd');
      expect(records.map((r) => r.k), ['out', 'cmd']);
      expect(records.first.d, 'previous result');
    });

    test('a command that was not echoed leaves the output alone', () {
      logger.output('~ # ');
      logger.input('ls');
      expect(records.map((r) => r.k), ['out', 'cmd']);
      expect(records.first.d, '~ #');
    });

    test('a typed secret stays hidden', () {
      logger.output('Password: ');
      logger.input('hunter2');
      expect(records.last.s, '<hidden input>');
    });
  });
}
