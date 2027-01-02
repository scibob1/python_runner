import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/log_record.dart';
import 'package:python_runner/features/ssh/application/log/session_logger.dart';

void main() {
  var recording = false;
  final records = <LogRecord>[];

  SessionLogger make() {
    recording = false;
    records.clear();
    return SessionLogger(
      sessionId: 's',
      sink: (_, record) => records.add(record),
      recording: () => recording,
    );
  }

  test('with recording off no output is collected', () {
    final logger = make()
      ..output('x' * 9000)
      ..output('done\r\n')
      ..flushOutput();
    expect(records, isEmpty);
    expect(logger.expectingSecret, isFalse);
    logger.dispose();
  });

  test('a password prompt is still noticed', () {
    final logger = make()
      ..output('${'x' * 5000}\r\n\x1b[1m[sudo] password for me:\x1b[0m ')
      ..flushOutput();
    expect(logger.expectingSecret, isTrue);
    // Later output does not take it back before something is typed.
    logger
      ..output('noise\r\n')
      ..flushOutput();
    expect(logger.expectingSecret, isTrue);
    logger.input('hunter2');
    expect(records.single.s, '<hidden input>');
    expect(logger.expectingSecret, isFalse);
    logger.dispose();
  });

  test('turning recording on again collects the output', () {
    final logger = make()
      ..output('before\r\n')
      ..flushOutput();
    recording = true;
    logger
      ..output('after\r\n')
      ..flushOutput();
    expect(records.single.d, 'after');
    logger.dispose();
  });
}
