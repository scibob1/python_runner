import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/terminal_session.dart';

class _FakeSession extends TerminalSession {
  _FakeSession() : super(id: 'fake-1', kind: 'local', title: 'fake');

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
  test('a fresh session was not away', () {
    final session = _FakeSession();
    expect(session.inBackground, isFalse);
    expect(session.backgroundEpisode, 0);
    expect(session.droppedWhileAway, isFalse);
    session.dispose();
  });

  test('going to the background starts an episode', () {
    final session = _FakeSession();
    session.noteAppState(foreground: false);
    session.noteAppState(foreground: false);
    expect(session.inBackground, isTrue);
    expect(session.backgroundEpisode, 1);
    expect(session.droppedWhileAway, isTrue);
    session.dispose();
  });

  test('just after coming back it still counts as away', () {
    final session = _FakeSession();
    session.noteAppState(foreground: false);
    session.noteAppState(foreground: true);
    expect(session.inBackground, isFalse);
    expect(session.droppedWhileAway, isTrue);
    session.dispose();
  });

  test('each time away is its own episode', () {
    final session = _FakeSession();
    session.noteAppState(foreground: false);
    session.noteAppState(foreground: true);
    session.noteAppState(foreground: false);
    expect(session.backgroundEpisode, 2);
    session.dispose();
  });

  test('coming to the foreground without having left changes nothing', () {
    final session = _FakeSession();
    session.noteAppState(foreground: true);
    expect(session.droppedWhileAway, isFalse);
    session.dispose();
  });
}
