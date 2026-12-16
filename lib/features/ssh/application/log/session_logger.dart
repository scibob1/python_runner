import 'dart:async';

import 'ansi.dart';
import 'log_record.dart';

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
  final StringBuffer _typed = StringBuffer();
  Timer? _timer;
  bool _expectSecret = false;
  bool _typing = false;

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

  /// A finished command line.
  void input(String line, {String actor = 'human'}) {
    flushOutput(echoOf: line);
    _typing = false;
    final hidden = _expectSecret;
    _expectSecret = false;
    _emit(
      LogRecord.now(
        k: 'cmd',
        s: hidden ? '<hidden input>' : line,
        sid: sessionId,
        a: actor,
        i: 0,
      ),
    );
  }

  /// Raw keystrokes (SSH sessions only see these): collects them into lines.
  void feedInput(String data, {String actor = 'human'}) {
    if (data.isEmpty) return;
    _typing = true;
    _timer?.cancel();
    _timer = _out.isEmpty ? null : Timer(typingHold, _flushAfterTyping);
    final runes = data.runes.toList();
    var i = 0;
    while (i < runes.length) {
      final rune = runes[i];
      i++;
      if (rune == 0x1b) {
        if (i < runes.length && (runes[i] == 0x5b || runes[i] == 0x4f)) {
          i++;
          while (i < runes.length && !(runes[i] >= 0x40 && runes[i] <= 0x7e)) {
            i++;
          }
          i++;
        } else {
          i++;
        }
        continue;
      }
      if (rune == 0x0d || rune == 0x0a) {
        if (rune == 0x0d && i < runes.length && runes[i] == 0x0a) i++;
        final line = _typed.toString();
        _typed.clear();
        if (line.trim().isNotEmpty || _expectSecret) {
          input(line, actor: actor);
        } else {
          // An empty Enter: nothing to pair the output with, so it goes back to
          // the normal schedule.
          _typing = false;
          _timer?.cancel();
          _timer = _out.isEmpty ? null : Timer(flushDelay, flushOutput);
        }
      } else if (rune == 0x7f || rune == 0x08) {
        final text = _typed.toString();
        if (text.isNotEmpty) {
          final chars = text.runes.toList()..removeLast();
          _typed
            ..clear()
            ..write(String.fromCharCodes(chars));
        }
      } else if (rune == 0x03) {
        _typed.clear();
        event('cmd', '^C', actor: actor);
      } else if (rune >= 0x20) {
        _typed.writeCharCode(rune);
      }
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
    final raw = _out.toString();
    _out.clear();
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
