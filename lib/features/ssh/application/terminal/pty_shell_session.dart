import 'dart:async';

import 'package:flutter_pty2/flutter_pty2.dart';

import 'pty_launchers.dart';
import 'pty_shell_support.dart';
import 'terminal_locale.dart';
import 'terminal_session.dart';

/// A shell on a real pseudo terminal. The shell does its own line editing,
/// echo, history and cursor handling; this class only moves bytes between the
/// PTY and the screen and tells the PTY the window size.
class PtyShellSession extends TerminalSession {
  PtyShellSession({
    required super.id,
    required super.title,
    required super.kind,
    required PtyLauncher launcher,
    Future<void> Function(String tempDir)? release,
  }) : _launcher = launcher,
       _release = release;

  final PtyLauncher _launcher;
  final Future<void> Function(String tempDir)? _release;

  /// Called when the PTY could not be opened the first time, with the reason.
  /// The session manager uses it to open a classic session instead.
  void Function(String reason)? onStartFailed;

  PtySession? _pty;
  StreamSubscription<String>? _outSub;
  int _generation = 0;
  String _tempDir = '';
  bool _hasRun = false;

  PtySize _currentSize() => PtySize(
    columns: terminal.viewWidth.clamp(1, 32767).toInt(),
    rows: terminal.viewHeight.clamp(1, 32767).toInt(),
  );

  void _reportStartFailure(String reason) {
    if (_hasRun) return;
    onStartFailed?.call(reason);
  }

  @override
  Future<void> start() async {
    final generation = ++_generation;
    setStatus(TerminalSessionStatus.connecting);
    await _stop();
    if (generation != _generation) return;
    info(tr('正在启动 PTY 终端 …', 'Starting the PTY terminal …'));

    final PtyLaunch launch;
    try {
      launch = await _launcher();
    } catch (e) {
      if (generation != _generation) return;
      error(tr('无法启动终端：$e', 'Cannot start the terminal: $e'));
      logger.event('session', 'failed to prepare: $e');
      setStatus(TerminalSessionStatus.failed, '$e');
      _reportStartFailure('$e');
      return;
    }
    if (generation != _generation) {
      unawaited(_releaseTemp(launch.tempDir));
      return;
    }
    _tempDir = launch.tempDir;
    if (launch.notice.isNotEmpty) info(launch.notice);

    try {
      final pty = await Pty.spawn(
        PtySpawnOptions(
          executable: launch.executable,
          arguments: launch.arguments,
          workingDirectory: launch.workingDirectory,
          environment: launch.environment,
          size: _currentSize(),
        ),
      );
      if (generation != _generation) {
        unawaited(_closePty(pty));
        unawaited(_releaseTemp(launch.tempDir));
        _tempDir = '';
        return;
      }
      _pty = pty;
      _hasRun = true;
      _outSub = pty.utf8Output().listen(emit);
      terminal.onOutput = (data) => _write(filter.apply(data), 'human');
      terminal.onResize = (width, height, pixelWidth, pixelHeight) {
        _resize(pty, width, height, pixelWidth, pixelHeight);
      };
      unawaited(
        pty.done.then(
          (exit) {
            if (generation != _generation) return;
            final text = switch (exit) {
              PtyExitCode(:final code) => ptyExitDescription(code: code),
              PtySignalExit(:final signal) => ptyExitDescription(
                signal: signal,
              ),
            };
            info(tr('[shell 已退出，$text]', '[shell exited, $text]'));
            logger.event('session', 'shell exited, $text');
            setStatus(TerminalSessionStatus.closed, text);
            unawaited(_releaseTemp(_takeTempDir()));
          },
          onError: (Object e) {
            if (generation != _generation) return;
            error(tr('[终端出错：$e]', '[Terminal error: $e]'));
            logger.event('session', 'terminal error: $e');
            setStatus(TerminalSessionStatus.failed, '$e');
            unawaited(_releaseTemp(_takeTempDir()));
          },
        ),
      );
      logger.event('session', 'opened pty shell', detail: launch.executable);
      setStatus(TerminalSessionStatus.running);
    } catch (e) {
      if (generation != _generation) return;
      final reason = _describeError(e);
      error(tr('启动 shell 失败：$reason', 'Could not start the shell: $reason'));
      logger.event(
        'session',
        'failed to start: $reason',
        detail: '${launch.executable} cwd=${launch.workingDirectory ?? '-'}',
      );
      setStatus(TerminalSessionStatus.failed, reason);
      unawaited(_releaseTemp(_takeTempDir()));
      _reportStartFailure(reason);
    }
  }

  /// The library's own message says little; the native error carries the
  /// stage that failed and the system error number.
  static String _describeError(Object e) {
    if (e is PtyException) {
      final native = e.nativeError;
      if (native != null) {
        return '${e.message} (${native.domain.name} ${native.kind.name} '
            'code=${native.code}: ${native.message})';
      }
    }
    return '$e';
  }

  void _resize(PtySession pty, int width, int height, int pw, int ph) {
    try {
      pty.resize(
        PtySize(
          columns: width.clamp(1, 32767).toInt(),
          rows: height.clamp(1, 32767).toInt(),
          pixelWidth: pw.clamp(0, 65535).toInt(),
          pixelHeight: ph.clamp(0, 65535).toInt(),
        ),
      );
    } catch (_) {
      // The shell has just ended; the exit handler reports it.
    }
  }

  void _write(String data, String actor) {
    final pty = _pty;
    if (pty == null || data.isEmpty) return;
    logger.feedInput(data, actor: actor);
    unawaited(pty.input.writeUtf8(data).catchError((Object _) {}));
  }

  @override
  void sendText(String text, {String actor = 'human'}) => _write(text, actor);

  @override
  void interrupt() => _write('\x03', 'human');

  String _takeTempDir() {
    final dir = _tempDir;
    _tempDir = '';
    return dir;
  }

  Future<void> _releaseTemp(String dir) async {
    final release = _release;
    if (dir.isEmpty || release == null) return;
    try {
      await release(dir);
    } catch (_) {
      // The directory is pruned on the next run anyway.
    }
  }

  Future<void> _closePty(PtySession pty) async {
    try {
      pty.sendSignal(
        PosixSignal.hup,
        target: PosixSignalTarget.shellProcessGroup,
      );
    } catch (_) {
      // Not supported or already gone.
    }
    try {
      pty.kill();
    } catch (_) {
      // Already gone.
    }
    try {
      await pty.close();
    } catch (_) {
      // Already closed.
    }
  }

  Future<void> _stop() async {
    final out = _outSub;
    final pty = _pty;
    _outSub = null;
    _pty = null;
    terminal.onOutput = null;
    terminal.onResize = null;
    await out?.cancel();
    if (pty != null) await _closePty(pty);
    await _releaseTemp(_takeTempDir());
  }

  @override
  Future<void> close() async {
    final wasAlive = isAlive;
    _generation++;
    await _stop();
    if (wasAlive) logger.event('session', 'closed');
    setStatus(TerminalSessionStatus.closed);
  }
}
