import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/log_record.dart';
import 'package:python_runner/features/ssh/application/log/session_logger.dart';

void main() {
  late List<LogRecord> records;

  SessionLogger make({
    Duration flushDelay = const Duration(milliseconds: 10),
    Duration typingHold = const Duration(hours: 1),
  }) {
    records = <LogRecord>[];
    return SessionLogger(
      sessionId: 'ssh-1',
      sink: (channel, record) => records.add(record),
      flushDelay: flushDelay,
      typingHold: typingHold,
    );
  }

  Future<void> pause([int ms = 80]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('output echoed while typing is held back and paired at Enter', () async {
    final logger = make();
    logger.feedInput('c');
    logger.output('\$ c');
    await pause();
    expect(records, isEmpty);
    logger.feedInput('d');
    logger.output('d');
    await pause();
    expect(records, isEmpty);
    logger.feedInput(' ~\r');
    expect(records.map((r) => r.k), ['cmd']);
    expect(records.single.s, 'cd ~');
  });

  test('a leftover prompt redraw from editing is not recorded', () {
    final logger = make(flushDelay: const Duration(days: 1));
    logger.feedInput('x');
    logger.output('\$ y');
    logger.feedInput('\r');
    expect(records.map((r) => r.k), ['cmd']);
  });

  test('a password prompt typed over is still recognised', () {
    final logger = make(flushDelay: const Duration(days: 1));
    logger.feedInput('h');
    logger.output('[sudo] password for me: ');
    logger.feedInput('unter2\r');
    expect(records.last.k, 'cmd');
    expect(records.last.s, '<hidden input>');
  });

  test('output after Enter is recorded on the normal schedule', () async {
    final logger = make();
    logger.feedInput('ls\r');
    logger.output('a\nb\n');
    await pause();
    expect(records.map((r) => r.k), ['cmd', 'out']);
    expect(records.last.d, 'a\nb');
  });

  test('output held back is released after typingHold without keys', () async {
    final logger = make(typingHold: const Duration(milliseconds: 20));
    logger.feedInput('a');
    logger.output('x\ny\n');
    await pause();
    expect(records.map((r) => r.k), ['out']);
  });

  test('an empty Enter returns to the normal schedule', () async {
    final logger = make();
    logger.feedInput('\r');
    logger.output('\$ ');
    logger.feedInput('\r');
    logger.output('\n\$ ');
    await pause();
    expect(records.where((r) => r.k == 'cmd'), isEmpty);
  });
}
