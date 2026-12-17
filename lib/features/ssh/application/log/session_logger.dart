import 'dart:async';

import 'ansi.dart';
import 'command_line_model.dart';
import 'log_record.dart';
import 'terminal_screen_text.dart';

typedef LogSink = void Function(LogChannel channel, LogRecord record);

final RegExp _secretPrompt = RegExp(
  r'(pass(word|phrase|code)|口令|密码)[^\n]{0,40}[:：]\s*$',
  caseSensitive: false,
);

/// [text] without the line a shell echoed for [command] (its prompt and the typed
/// text), when that line is the last thing in [text]. A real terminal (PTY, SSH)
/// echoes what is typed, so without this the command would be logged twice: once
/// as the command and once as the first line of the output.
String withoutEcho(String text, String command) {
  final typed = command.trim();
  if (typed.isEmpty) return text;
  final body = text.trimRight();
  if (!body.endsWith(typed)) return text;
  final commandStart = body.length - typed.length;
  final lineStart =
      commandStart == 0 ? 0 : body.lastIndexOf('\n', commandStart - 1) + 1;
  return body.substring(0, lineStart);
}

/// Writes what happens in one terminal session to the terminal log.
///
/// Output is collected into blocks (about a second or 4000 characters) and
/// stored without control sequences. A line typed right after a password
/// prompt is recorded as hidden, never as text.
///
/// While keystrokes are coming in ([feedInput]) the output is the shell echoing
/// them, so it is held back until Enter (or [typingHold] without a key) instead
/// of being cut into pieces every second.
///
/// The command of a keystroke session is what the shell executes: the keys are
/// followed through a [CommandLineModel] (cursor moves, inserts, deletes, kill
/// and yank, paste). When a key the model cannot follow was used (history,
/// completion), the command is read off the screen line instead, and when that
/// is not possible either the record says it may be inexact.
class SessionLogger {
  SessionLogger({
    required this.sessionId,
    required this.sink,
    this.flushDelay = const Duration(seconds: 1),
    this.typingHold = const Duration(seconds: 5),
  });

  final String sessionId;
  final LogSink sink;
  final Duration flushDelay;

  /// How long output stays held back after the last key.
  final Duration typingHold;

  final StringBuffer _out = StringBuffer();
  final CommandLineModel _model = CommandLineModel();
  Timer? _timer;
  bool _expectSecret = false;
  bool _typing = false;

  /// The shell prompt as it was when the current line was started, and the
  /// screen text before the held-back output (the prompt, when it had already
  /// been logged). Both are unknown (null / empty) when they cannot be trusted.
  String? _promptLine;
  String _screenBase = '';

  /// Last screen line of the most recently logged output.
  String _lastScreenLine = '';

  /// True while the terminal is showing a password prompt: the next typed
  /// line is recorded as hidden. Call [flushOutput] first for a fresh answer.
  bool get expectingSecret => _expectSecret;

  void _emit(LogRecord record) => sink(LogChannel.terminal, record);

  /// A key event of the session itself (opened, closed, failed, ...).
  void event(
    String kind,
    String summary, {
    int importance = 0,
    String? detail,
    String actor = 'system',
  }) {
    flushOutput();
    _typing = false;
    _emit(
      LogRecord.now(
        k: kind,
        s: summary,
        sid: sessionId,
        a: actor,
        i: importance,
        d: detail,
      ),
    );
  }

  /// A finished command line. [keys] are the editing keys used on it (shown in
  /// the detail); [approximate] says the text could not be confirmed.
  void input(
    String line, {
    String actor = 'human',
    String? keys,
    bool approximate = false,
  }) {
    flushOutput(echoOf: line);
    _typing = false;
    _lastScreenLine = '';
    final hidden = _expectSecret;
    _expectSecret = false;
    final notes = <String>[];
    if (keys != null && keys.isNotEmpty) notes.add('按键: $keys');
    if (approximate) {
      notes.add('用过历史或补全，屏幕上也无法还原，这条命令可能与实际执行的不同');
    }
    _emit(
      LogRecord.now(
        k: 'cmd',
        s: hidden ? '<hidden input>' : line,
        sid: sessionId,
        a: actor,
        i: 0,
        d: hidden || notes.isEmpty ? null : notes.join('\n'),
      ),
    );
  }

  void _holdOutputWhileTyping() {
    _timer?.cancel();
    _timer = _out.isEmpty ? null : Timer(typingHold, _flushAfterTyping);
  }

  void _rememberPrompt() {
    if (_out.isEmpty) {
      _screenBase = _lastScreenLine;
      _promptLine = _lastScreenLine.isEmpty ? null : _lastScreenLine;
    } else {
      _screenBase = '';
      final shown = renderScreenLines(_out.toString()).last;
      _promptLine = shown.isEmpty ? null : shown;
    }
  }

  /// The command as the screen shows it: what follows the prompt on the last
  /// line. Null when the prompt is unknown or does not match.
  String? _commandFromScreen() {
    final prompt = _promptLine;
    if (prompt == null || _out.isEmpty) return null;
    final last = renderScreenLines('$_screenBase${_out.toString()}').last;
    if (!last.startsWith(prompt)) return null;
    final rest = last.substring(prompt.length).trim();
    return rest.isEmpty ? null : rest;
  }

  bool _peekSecret() {
    if (_out.isEmpty) return false;
    final text = plainText(_out.toString());
    final tail = text.length > 160 ? text.substring(text.length - 160) : text;
    return _secretPrompt.hasMatch(tail);
  }

  void _enter(LineEvent e, String actor) {
    final secret = _expectSecret || _peekSecret();
    var command = e.text;
    var approximate = false;
    if (!secret && e.uncertain) {
      final shown = _commandFromScreen();
      if (shown != null) {
        command = shown;
      } else {
        approximate = true;
      }
    }
    if (command.trim().isEmpty && !secret) {
      // An empty Enter: nothing to pair the output with, so it goes back to the
      // normal schedule.
      _typing = false;
      _timer?.cancel();
      _timer = _out.isEmpty ? null : Timer(flushDelay, flushOutput);
      return;
    }
    input(command, actor: actor, keys: e.keys, approximate: approximate);
  }

  /// Raw keystrokes (SSH and PTY sessions only see these): follows them through
  /// the line editor model and logs each finished line.
  void feedInput(String data, {String actor = 'human'}) {
    if (data.isEmpty) return;
    if (!_typing && _model.isFresh) _rememberPrompt();
    _typing = true;
    _holdOutputWhileTyping();
    for (final e in _model.feed(data)) {
      if (e.kind == LineEventKind.interrupt) {
        event('cmd', '^C', actor: actor);
      } else {
        _enter(e, actor);
      }
    }
    if (!_typing && !_model.isFresh) {
      _typing = true;
      _holdOutputWhileTyping();
    }
  }

  /// Output as the terminal received it (with control sequences).
  void output(String raw) {
    _out.write(raw);
    if (_typing) {
      _timer ??= Timer(typingHold, _flushAfterTyping);
    } else if (_out.length >= 4000) {
      flushOutput();
    } else {
      _timer ??= Timer(flushDelay, flushOutput);
    }
  }

  void _flushAfterTyping() {
    _typing = false;
    flushOutput();
  }

  /// Writes the collected output as one record. With [echoOf], the shell's echo
  /// of that command is left out (see [withoutEcho]). Redraws of the prompt line
  /// (backspaces, cursor moves) leave no text, so a block of only those is not
  /// recorded.
  ///
  /// When the line was typed with keys and, after the echo is removed, only one
  /// line is left, that line is the shell redrawing the prompt while the line
  /// was edited (arrow keys, history, completion), not output, and it is not
  /// recorded. A password prompt is the exception.
  void flushOutput({String? echoOf}) {
    _timer?.cancel();
    _timer = null;
    if (_out.isEmpty) return;
    // Output logged in the middle of a line being typed: the screen line can no
    // longer be rebuilt from what is held back.
    if (echoOf == null && _typing) _promptLine = null;
    final raw = _out.toString();
    _out.clear();
    final screen = renderScreenLines(raw);
    if (screen.isNotEmpty) _lastScreenLine = screen.last;
    var text = plainText(raw);
    final tail = text.length > 160 ? text.substring(text.length - 160) : text;
    final secretPrompt = _secretPrompt.hasMatch(tail);
    if (secretPrompt) _expectSecret = true;
    if (echoOf != null) text = withoutEcho(text, echoOf);
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final lines = trimmed.split('\n');
    if (echoOf != null && _typing && lines.length == 1 && !secretPrompt) return;
    final headline = lines.first.length > 100
        ? '${lines.first.substring(0, 100)}…'
        : lines.first;
    _emit(
      LogRecord.now(
        k: 'out',
        s: lines.length > 1 ? '$headline  (+${lines.length - 1} lines)' : headline,
        sid: sessionId,
        i: 1,
        d: trimmed,
      ),
    );
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    flushOutput();
  }
}
