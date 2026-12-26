import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/terminal_session.dart';

class _FakeSession extends TerminalSession {
  _FakeSession(String kind) : super(id: 'fake-$kind', kind: kind, title: 'fake');

  @override
  Future<void> start() async {}

  @override
  Future<void> close() async {}

  @override
  void sendText(String text, {String actor = 'human'}) {}

  @override
  void interrupt() {}
}

void main() {
  test('a swipe is not turned into arrow keys on an SSH terminal', () {
    final session = _FakeSession('ssh');
    expect(session.filter.simulateScroll, isFalse);
    session.dispose();
  });

  test('other terminals keep the usual behaviour', () {
    for (final kind in <String>['local', 'local-pty', 'debian-pty']) {
      final session = _FakeSession(kind);
      expect(session.filter.simulateScroll, isTrue, reason: kind);
      session.dispose();
    }
  });
}
