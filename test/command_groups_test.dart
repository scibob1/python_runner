import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/command_groups.dart';
import 'package:python_runner/features/ssh/application/log/log_record.dart';

void main() {
  var clock = 0;

  LogRecord rec(String k, String s, {String sid = 's1', String? d, int gap = 1000}) {
    clock += gap;
    return LogRecord(t: clock, k: k, s: s, sid: sid, d: d);
  }

  setUp(() => clock = 0);

  /// Records as the log page has them: newest first.
  List<LogRecord> newestFirst(List<LogRecord> chronological) =>
      chronological.reversed.toList();

  test('a command takes the output that follows it', () {
    final groups = groupByCommand(newestFirst([
      rec('session', 'connected as me'),
      rec('cmd', 'ls'),
      rec('out', 'a  (+1 lines)', d: 'a\nb'),
      rec('cmd', 'pwd'),
      rec('out', '/home', d: '/home'),
    ]));
    expect(groups.map((g) => g.kind), [
      CommandGroupKind.command,
      CommandGroupKind.command,
      CommandGroupKind.event,
    ]);
    expect(groups[0].head.s, 'pwd');
    expect(groups[0].outputText, '/home');
    expect(groups[1].head.s, 'ls');
    expect(groups[1].outputText, 'a\nb');
    expect(groups[1].outputLines, 2);
  });

  test('several output records belong to one command, in order', () {
    final groups = groupByCommand(newestFirst([
      rec('cmd', 'make'),
      rec('out', 'one', d: 'one'),
      rec('out', 'two', d: 'two'),
    ]));
    expect(groups.single.outputs.length, 2);
    expect(groups.single.outputText, 'one\ntwo');
  });

  test('sessions are followed separately when they interleave', () {
    final groups = groupByCommand(newestFirst([
      rec('cmd', 'a', sid: 's1'),
      rec('cmd', 'b', sid: 's2'),
      rec('out', 'from-a', sid: 's1', d: 'from-a'),
      rec('out', 'from-b', sid: 's2', d: 'from-b'),
    ]));
    final byCommand = {for (final g in groups) g.head.s: g.outputText};
    expect(byCommand, {'a': 'from-a', 'b': 'from-b'});
  });

  test('Ctrl+C and lifecycle events stay inside the running command', () {
    final groups = groupByCommand(newestFirst([
      rec('cmd', 'sleep 100'),
      rec('lifecycle', 'paused'),
      rec('lifecycle', 'app was frozen for about 110s'),
      rec('cmd', '^C'),
      rec('out', '', d: '^C'),
    ]));
    expect(groups.length, 1);
    expect(groups.single.inline.map((r) => r.s), [
      'paused',
      'app was frozen for about 110s',
      '^C',
    ]);
  });

  test('output with no command before it is its own group', () {
    final groups = groupByCommand(newestFirst([
      rec('out', 'banner', d: 'banner'),
      rec('cmd', 'ls'),
    ]));
    expect(groups.map((g) => g.kind), [
      CommandGroupKind.command,
      CommandGroupKind.output,
    ]);
  });

  test('a session event closes the running command', () {
    final groups = groupByCommand(newestFirst([
      rec('cmd', 'top'),
      rec('session', 'ended'),
      rec('out', 'later', d: 'later'),
    ]));
    expect(groups.map((g) => g.kind), [
      CommandGroupKind.output,
      CommandGroupKind.event,
      CommandGroupKind.command,
    ]);
  });

  test('the duration runs to the last output', () {
    final groups = groupByCommand(newestFirst([
      rec('cmd', 'sleep 2'),
      rec('out', 'done', d: 'done', gap: 2000000),
    ]));
    expect(groups.single.duration, const Duration(seconds: 2));
    final alone = groupByCommand(newestFirst([rec('cmd', 'x')]));
    expect(alone.single.duration, isNull);
  });

  test('search looks at the command, the output and the events', () {
    final group = groupByCommand(newestFirst([
      rec('cmd', 'grep Foo data'),
      rec('out', 'hit', d: 'line with NEEDLE'),
      rec('lifecycle', 'paused'),
    ])).single;
    expect(group.matches('foo'), isTrue);
    expect(group.matches('needle'), isTrue);
    expect(group.matches('paused'), isTrue);
    expect(group.matches('absent'), isFalse);
  });
}
