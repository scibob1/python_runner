import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/tmux_exit.dart';

void main() {
  test('a detach names the session', () {
    final exit = parseTmuxExit('\r\n[detached (from session pyrunner)]\r\n');
    expect(exit!.kind, TmuxExitKind.detached);
    expect(exit.session, 'pyrunner');
  });

  test('older tmux prints a plain [detached]', () {
    final exit = parseTmuxExit('[detached]');
    expect(exit!.kind, TmuxExitKind.detached);
    expect(exit.session, isNull);
  });

  test('the other endings', () {
    expect(parseTmuxExit('[exited]')!.kind, TmuxExitKind.exited);
    expect(parseTmuxExit('[terminated]')!.kind, TmuxExitKind.terminated);
    expect(
      parseTmuxExit('[server exited unexpectedly]')!.kind,
      TmuxExitKind.serverLost,
    );
    expect(parseTmuxExit('[lost server]')!.kind, TmuxExitKind.serverLost);
  });

  test('an attach that found nothing', () {
    expect(
      parseTmuxExit("can't find session: run-x\r\n")!.kind,
      TmuxExitKind.notFound,
    );
    expect(parseTmuxExit('no sessions')!.kind, TmuxExitKind.notFound);
  });

  test('control sequences around the message do not matter', () {
    final exit = parseTmuxExit(
      '\x1b[?1049l\x1b[23;0;0t\x1b[?25h[detached (from session job-2)]\r\n',
    );
    expect(exit!.kind, TmuxExitKind.detached);
    expect(exit.session, 'job-2');
  });

  test('the last message wins', () {
    final exit = parseTmuxExit('[detached (from session a)]\n[exited]');
    expect(exit!.kind, TmuxExitKind.exited);
  });

  test('no message means null', () {
    expect(parseTmuxExit(''), isNull);
    expect(parseTmuxExit('user@host:~\$ ls\nfile.txt\n'), isNull);
    expect(parseTmuxExit('see [docs] and [exited soon]'), isNull);
  });
}
