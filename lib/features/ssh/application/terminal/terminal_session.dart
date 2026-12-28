import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:xterm2/xterm.dart' show Terminal;

import '../../presentation/widgets/terminal_pane.dart' show TerminalInputFilter;
import '../log/ansi.dart';
import '../log/cast_store.dart';
import '../log/session_logger.dart';
import '../log/terminal_casts.dart';
import '../log/terminal_logs.dart';
import '../log/ui_cost.dart';
import '../python_launch.dart';
import '../ssh_connection.dart' show HostKeyPrompt;
import 'output_ring.dart';
import 'wrap_aware_echo.dart';

export 'output_ring.dart';

/// What a session needs from the screen it is shown on: dialogs, and the
/// run console for the built-in `python` command. A session started while no
/// terminal page is open has no host and degrades gracefully.
abstract interface class TerminalHost {
  Future<void> launchPython(PythonLaunch launch);

  List<String> scriptNames();

  Future<String> readScript(String name);

  Future<String?> askSecret(String title);

  Future<bool> confirmHostKey(HostKeyPrompt prompt);
}

enum TerminalSessionStatus { idle, connecting, running, closed, failed }

/// How long after the app comes back to the foreground a connection that
/// ends still counts as having been dropped while the app was away.
const Duration kAwayGrace = Duration(seconds: 15);

/// One terminal: its screen, its output history, its log, and a way to type
/// into it. The same object is used by the person (keyboard) and the AI
/// (`sendText`), so both see the same terminal.
abstract class TerminalSession extends ChangeNotifier {
  TerminalSession({
    required this.id,
    required this.kind,
    required String title,
    TerminalLogs? logs,
  }) : _title = title {
    logger = SessionLogger(
      sessionId: id,
      columns: () => terminal.viewWidth,
      recording: () => (logs ?? TerminalLogs.instance).recordTerminal,
      sink: (channel, record) => (logs ?? TerminalLogs.instance).add(
        channel,
        record,
      ),
    );
    // A swipe must not turn into arrow keys on a server (see the filter).
    filter.simulateScroll = kind != 'ssh';
    // While a program such as apt asks a question, the system behind a real
    // terminal erases with plain backspaces, which stop at the start of a
    // wrapped row unless reverse wraparound (mode 45) is on.
    if (kind == 'ssh' || kind.endsWith('-pty')) terminal.write('\x1b[?45h');
  }

  final String id;

  /// `local` or `ssh`.
  final String kind;

  String _title;
  String get title => _title;
  set title(String value) {
    _title = value;
    notifyListeners();
  }

  final Terminal terminal = Terminal(maxLines: 10000);
  final TerminalInputFilter filter = TerminalInputFilter();
  final OutputRing ring = OutputRing();
  late final SessionLogger logger;

  /// The output with its timing, saved for the replay page. Null for servers.
  late final CastWriter? cast = terminalCastWriter(
    id: id,
    kind: kind,
    size: () => (terminal.viewWidth, terminal.viewHeight),
  );

  TerminalHost? host;

  TerminalSessionStatus _status = TerminalSessionStatus.idle;
  String? statusDetail;

  TerminalSessionStatus get status => _status;

  bool get isAlive =>
      _status == TerminalSessionStatus.connecting ||
      _status == TerminalSessionStatus.running;

  /// Whether the app is in the background, and how many times it has gone
  /// there. Kept up to date by the lifecycle log through [noteAppState].
  bool inBackground = false;
  int backgroundEpisode = 0;
  DateTime? _lastResumedAt;

  /// Called when the app moves to the foreground or the background.
  void noteAppState({required bool foreground}) {
    if (foreground) {
      if (inBackground) _lastResumedAt = DateTime.now();
      inBackground = false;
    } else {
      if (!inBackground) backgroundEpisode++;
      inBackground = true;
    }
  }

  /// True while the app is in the background and for [kAwayGrace] after it
  /// came back: a connection that ends then was most likely lost while the
  /// system had the app frozen.
  bool get droppedWhileAway {
    if (inBackground) return true;
    final resumed = _lastResumedAt;
    return resumed != null && DateTime.now().difference(resumed) < kAwayGrace;
  }

  /// The app is in front again after being away for [away]. Sessions that
  /// can lose something while the app is frozen check on it here.
  Future<void> onForeground(Duration away) async {}

  @protected
  void setStatus(TerminalSessionStatus value, [String? detail]) {
    _status = value;
    statusDetail = detail;
    notifyListeners();
  }

  /// Shows [raw] on the screen, keeps it for readers and records it. With
  /// `log: false` it is shown and kept for readers but not written to the log
  /// (for text that names the server).
  @protected
  void emit(String raw, {bool log = true}) {
    UiCost.measure('screen write', () => terminal.write(raw));
    UiCost.measure('output ring', () => ring.append(stripAnsi(raw)));
    if (log) {
      cast?.add(raw);
      UiCost.measure('log collect', () => logger.output(raw));
    }
  }

  /// Local echo of typed characters: shown and readable, but not logged as
  /// output (the command itself is logged as a command).
  ///
  /// Erasing at the start of a wrapped row moves the cursor up explicitly
  /// instead of relying on a backspace to wrap back (see wrap_aware_echo.dart).
  @protected
  void echo(String text) {
    writeWrapAwareEcho(
      text,
      cursorX: () => terminal.buffer.cursorX,
      cursorY: () => terminal.buffer.cursorY,
      columns: () => terminal.viewWidth,
      write: (data) {
        terminal.write(data);
        cast?.add(data);
      },
    );
    ring.append(stripAnsi(text));
  }

  void info(String text, {bool log = true}) =>
      emit('\x1b[90m$text\x1b[0m\r\n', log: log);

  void error(String text, {bool log = true}) =>
      emit('\x1b[31m$text\x1b[0m\r\n', log: log);

  Future<void> start();

  Future<void> close();

  Future<void> restart() async {
    await close();
    await start();
  }

  /// Types [text] as if it came from the keyboard. [actor] is `human` or `ai`
  /// and decides how the command is attributed in the logs.
  void sendText(String text, {String actor = 'human'});

  /// Ctrl+C.
  void interrupt();

  Map<String, Object?> describe() => <String, Object?>{
        'id': id,
        'kind': kind,
        'title': title,
        'status': status.name,
        if (statusDetail != null) 'detail': statusDetail,
        'output_cursor': ring.end,
      };

  @override
  void dispose() {
    logger.dispose();
    unawaited(cast?.flush());
    super.dispose();
  }
}
