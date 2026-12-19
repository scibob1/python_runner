import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/log_record.dart';
import 'package:python_runner/features/ssh/application/log/session_logger.dart';

void main() {
  late List<LogRecord> records;

  SessionLogger make({
    Duration flushDelay = const Duration(days: 1),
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

  Iterable<LogRecord> cmds() => records.where((r) => r.k == 'cmd');

  test('moving the cursor and inserting records the executed command', () {
    final logger = make();
    logger.output('\$ ');
    logger.feedInput('echo hllo');
    logger.output('echo hllo');
    logger.feedInput('\x1b[D\x1b[D\x1b[D');
    logger.output('\x1b[3D');
    logger.feedInput('e');
    logger.output('\x1b[1@e');
    logger.feedInput('\r');
    expect(records.map((r) => r.k), ['cmd']);
    expect(records.single.s, 'echo hello');
    expect(records.single.d, contains('←×3'));
  });

  test('an old command from history is read off the screen', () {
    final logger = make();
    logger.output('\$ ');
    logger.feedInput('\x1b[A');
    logger.output('ls -x');
    logger.feedInput('\r');
    expect(records.map((r) => r.k), ['cmd']);
    expect(records.single.s, 'ls -x');
    expect(records.single.d, contains('↑'));
  });

  test('history works when the prompt was already logged', () async {
    final logger = make(flushDelay: const Duration(milliseconds: 10));
    logger.output('\$ ');
    await pause();
    logger.feedInput('\x1b[A');
    logger.output('ls');
    logger.feedInput('\r');
    expect(cmds().single.s, 'ls');
  });

  test('completion is read off the screen too', () {
    final logger = make();
    logger.output('me@h:~\$ ');
    logger.feedInput('cd Doc\t');
    logger.output('cd Doc');
    logger.output('uments/');
    logger.feedInput('\r');
    expect(cmds().single.s, 'cd Documents/');
  });

  test('a command that cannot be confirmed is marked as inexact', () {
    final logger = make();
    logger.feedInput('ls\t');
    logger.output('whatever');
    logger.feedInput('\r');
    expect(cmds().single.s, 'ls');
    expect(cmds().single.d, contains('可能'));
  });

  test('Enter on a recalled line with nothing visible records nothing', () {
    final logger = make();
    logger.feedInput('\x1b[A\r');
    expect(cmds(), isEmpty);
  });

  test('plain typing has no detail', () {
    final logger = make();
    logger.feedInput('ls -l\r');
    expect(cmds().single.s, 'ls -l');
    expect(cmds().single.d, isNull);
  });
}
