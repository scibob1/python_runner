import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/pty_shell_session.dart';
import 'package:python_runner/features/ssh/application/terminal/terminal_session.dart';

void main() {
  test('a PTY that cannot be prepared reports the failure once', () async {
    final reasons = <String>[];
    final session = PtyShellSession(
      id: 'pty-local-1',
      title: 'Shell PTY 1',
      kind: 'local-pty',
      launcher: () async => throw StateError('no pty here'),
    )..onStartFailed = reasons.add;
    await session.start();
    expect(session.status, TerminalSessionStatus.failed);
    expect(reasons.length, 1);
    expect(reasons.single, contains('no pty here'));
    session.dispose();
  });

  test('without a listener a failed start only marks the session failed', () async {
    final session = PtyShellSession(
      id: 'pty-local-2',
      title: 'Shell PTY 2',
      kind: 'local-pty',
      launcher: () async => throw StateError('boom'),
    );
    await session.start();
    expect(session.status, TerminalSessionStatus.failed);
    session.dispose();
  });
}
