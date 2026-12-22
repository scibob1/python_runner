import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart' show SSHSession;

import '../../domain/ssh_profile.dart';
import '../log/log_redaction.dart';
import '../ssh_command_builder.dart';
import '../ssh_connection.dart';
import '../ssh_profile_store.dart';
import 'reconnect_backoff.dart';
import 'ssh_log_safety.dart';
import 'terminal_locale.dart';
import 'terminal_session.dart';
import 'tmux_exit.dart';

/// Window size changes are sent to the server after this quiet time. The
/// on-screen keyboard resizes the terminal several times while it slides in,
/// and the remote shell redraws its prompt for every size it is told.
const Duration kSshResizeDebounce = Duration(milliseconds: 300);

/// After the app was away this long the connection is checked when it comes
/// back (the system freezes the app a few seconds after it leaves the screen).
const Duration kProbeAfterAway = Duration(seconds: 5);

/// While a tmux session is open and the app is in front, the server is asked
/// every [kWatchdogInterval] whether it is still there. A connection that went
/// silent (a dead mobile network, a NAT that forgot it) never reports an error
/// by itself and would otherwise look open until the system gives up on the
/// socket, which takes many minutes. [kProbeFailuresToDrop] answers in a row
/// missing, each waited for [kProbeTimeout], count as a lost connection.
const Duration kWatchdogInterval = Duration(seconds: 20);
const Duration kProbeTimeout = Duration(seconds: 8);
const int kProbeFailuresToDrop = 2;

/// A connection that has lasted this long counts as stable: the reconnect
/// delays start from the beginning again.
const Duration kStableAfter = Duration(seconds: 30);

/// How much of the newest output is kept to read tmux's parting message from.
const int kRecentOutputChars = 600;

/// A script that is uploaded and run instead of opening a login shell.
class SshRemoteTask {
  const SshRemoteTask({required this.fileName, required this.content});

  final String fileName;
  final String content;
}

/// A shell (or a remote script run) on an SSH host.
///
/// With [SshProfile.useTmux] the shell, or the script run, happens inside a
/// tmux session on the server. A lost connection then only detaches tmux: what
/// runs in it keeps running, and the reconnect attaches to the same session
/// again (for a script run it only attaches, it never starts the script a
/// second time). The session is reconnected automatically (with growing,
/// randomised delays) when the connection was lost while the app was away or
/// broke with an error, and never when the user or the server ended the shell
/// on purpose. When tmux ends the connection itself, the screen says why.
///
/// What is written to the log about the connection is the user name only; the
/// server's name and address, the port and everything about the login stay on
/// the screen (see [redactConnectionDetails] and [safeErrorKind]).
class SshSession extends TerminalSession {
  SshSession({
    required super.id,
    required this.profile,
    this.task,
    this.tmuxSlot = 1,
  }) : super(
          kind: 'ssh',
          title: task == null
              ? profile.name
              : '${profile.name} · ${task.fileName}',
        ) {
    logger.redact = (text) => redactConnectionDetails(text, host: profile.host);
  }

  final SshProfile profile;
  final SshRemoteTask? task;

  /// Which tab of this host this is (1 for the first one open): further tabs
  /// use their own tmux session so that they do not take each other over.
  final int tmuxSlot;

  final ReconnectBackoff _backoff = ReconnectBackoff();

  SshConnection? _connection;
  SSHSession? _session;
  StreamSubscription<String>? _outSub;
  StreamSubscription<String>? _errSub;
  Timer? _resizeTimer;
  Timer? _retryTimer;
  Timer? _watchdog;
  Timer? _stableTimer;
  int _generation = 0;
  DateTime? _connectedAt;
  bool _hasConnected = false;
  int _autoReconnectEpisode = -1;
  bool _reconnectWhenBack = false;
  bool _recovering = false;
  bool _autoAttempt = false;
  bool _probing = false;
  int _probeFailures = 0;
  String _recent = '';

  /// Whether the script run was started on the server already, so that an
  /// automatic reconnect attaches to it instead of uploading and starting it
  /// again.
  bool _taskStarted = false;

  /// Whether what runs here lives in tmux on the server (a shell or a script).
  bool get _tmux => profile.useTmux;

  /// The tmux session this tab uses on the server.
  String get tmuxSessionName => tmuxSessionFor(profile.tmuxSession, tmuxSlot);

  Future<void> _teardown() async {
    terminal.onOutput = null;
    terminal.onResize = null;
    _resizeTimer?.cancel();
    _resizeTimer = null;
    _watchdog?.cancel();
    _watchdog = null;
    _stableTimer?.cancel();
    _stableTimer = null;
    final out = _outSub;
    final err = _errSub;
    _outSub = null;
    _errSub = null;
    await out?.cancel();
    await err?.cancel();
    _session?.close();
    _session = null;
    _connection?.close();
    _connection = null;
  }

  @override
  Future<void> start() async {
    final generation = ++_generation;
    final automatic = _autoAttempt;
    _autoAttempt = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    _reconnectWhenBack = false;
    setStatus(TerminalSessionStatus.connecting);
    await _teardown();
    if (generation != _generation) return;
    _recent = '';

    // The screen may name the server; the log only says who connects.
    info(
      tr(
        '正在连接 ${profile.endpoint} …',
        'Connecting to ${profile.endpoint} …',
      ),
      log: false,
    );
    logger.event(
      'session',
      automatic ? 'reconnecting' : 'connecting',
      detail: 'user ${profile.username}',
    );
    final connection = SshConnection(profile);
    try {
      final secrets = await SshProfileStore.instance.loadSecrets(profile.id);
      _connection = connection;
      // An automatic attempt never asks anything: a prompt that nobody is
      // there to answer, a host key nobody confirmed and a password that the
      // server refused must not be retried on their own.
      await connection.connect(
        secrets: secrets,
        askPassword: () async =>
            automatic ? null : host?.askSecret(tr('输入密码', 'Password')),
        askPassphrase: () async => automatic
            ? null
            : host?.askSecret(tr('输入私钥口令', 'Key passphrase')),
        confirmHostKey: (prompt) async =>
            automatic ? false : await host?.confirmHostKey(prompt) ?? false,
      );
      if (generation != _generation) {
        connection.close();
        return;
      }

      final cols = terminal.viewWidth;
      final rows = terminal.viewHeight;
      final task = this.task;
      final SSHSession session;
      if (task == null) {
        if (_tmux) {
          info(
            tr(
              '[tmux 会话 $tmuxSessionName：断线后服务器上的程序继续运行，重连会接回来]',
              '[tmux session $tmuxSessionName: programs on the server keep running when the connection drops, and a reconnect attaches to it again]',
            ),
          );
          session = await connection.execPty(
            buildTmuxShellCommand(tmuxSessionName),
            cols,
            rows,
          );
        } else {
          session = await connection.openShell(cols, rows);
        }
      } else if (_tmux) {
        final runName = tmuxRunSessionName(task.fileName);
        info(
          tr(
            '[tmux 会话 $runName：断线后脚本继续运行，重连会接回来；脚本结束后按回车关闭]',
            '[tmux session $runName: the script keeps running if the connection drops and a reconnect attaches to it; press Enter to close once it has ended]',
          ),
        );
        if (automatic && _taskStarted) {
          // Only attach: the script may have finished, and then it must not
          // run a second time.
          session = await connection.execPty(
            buildTmuxRunCommand(runName, attachOnly: true),
            cols,
            rows,
          );
        } else {
          final fileName = safeRemoteFileName(task.fileName);
          info(tr('正在上传 $fileName …', 'Uploading $fileName …'));
          await connection.uploadText(
            buildUploadCommand(
              remoteDir: profile.remoteDir,
              fileName: fileName,
            ),
            task.content,
          );
          await connection.uploadText(
            buildRunnerUploadCommand(runName),
            buildRunnerScript(
              remoteDir: profile.remoteDir,
              fileName: fileName,
              pythonCommand: profile.pythonCommand,
            ),
          );
          if (generation != _generation) {
            connection.close();
            return;
          }
          session = await connection.execPty(
            buildTmuxRunCommand(runName),
            cols,
            rows,
          );
        }
        _taskStarted = true;
      } else {
        final fileName = safeRemoteFileName(task.fileName);
        info(tr('正在上传 $fileName …', 'Uploading $fileName …'));
        await connection.uploadText(
          buildUploadCommand(
            remoteDir: profile.remoteDir,
            fileName: fileName,
          ),
          task.content,
        );
        if (generation != _generation) {
          connection.close();
          return;
        }
        session = await connection.execPty(
          buildRunCommand(
            remoteDir: profile.remoteDir,
            fileName: fileName,
            pythonCommand: profile.pythonCommand,
          ),
          cols,
          rows,
        );
      }
      if (generation != _generation) {
        session.close();
        connection.close();
        return;
      }
      unawaited(SshProfileStore.instance.setLastProfileId(profile.id));
      _attach(session, generation);
    } on SshCancelled {
      connection.close();
      if (generation == _generation) {
        _recovering = false;
        info(
          automatic
              ? tr(
                  '[需要输入凭据，自动重连已停止；点右上角刷新手动重连]',
                  '[Credentials are needed, so automatic reconnect stopped; tap refresh to reconnect]',
                )
              : tr('已取消', 'Cancelled'),
        );
        logger.event('session', 'connection cancelled');
        setStatus(TerminalSessionStatus.failed, 'cancelled');
      }
    } catch (e) {
      connection.close();
      if (generation == _generation) {
        final kind = safeErrorKind(e);
        error(_describe(e), log: false);
        logger.event('session', 'connection failed', detail: kind);
        setStatus(TerminalSessionStatus.failed, kind);
        if (_recovering && isRetryableConnectError(e)) {
          _scheduleRetry();
        } else if (_recovering) {
          _recovering = false;
          info(
            tr(
              '[这个错误重试不会好，自动重连已停止]',
              '[Retrying will not help with this error, so automatic reconnect stopped]',
            ),
          );
        }
      }
    }
  }

  /// Needs no screen, so it lives here rather than with the UI strings.
  String _describe(Object error) {
    if (error is SshFailure) {
      return switch (error.kind) {
        SshFailureKind.noPrivateKey => tr(
            '这个主机没有保存私钥。',
            'No private key is saved for this host.',
          ),
        SshFailureKind.badKey => tr(
            '无法读取私钥：${error.detail}',
            'Cannot read the private key: ${error.detail}',
          ),
        SshFailureKind.uploadFailed => tr(
            '上传脚本失败：${error.detail}',
            'Uploading the script failed: ${error.detail}',
          ),
      };
    }
    return '$error';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  /// Between the old screen and the new connection, so it is clear where the
  /// earlier session ends.
  void _separator() {
    final now = DateTime.now();
    final clock = '${_two(now.hour)}:${_two(now.minute)}:${_two(now.second)}';
    info(
      tr(
        '──────── 已重新连接 $clock ────────',
        '──────── reconnected at $clock ────────',
      ),
    );
  }

  void _receive(String chunk) {
    final joined = '$_recent$chunk';
    _recent = joined.length > kRecentOutputChars
        ? joined.substring(joined.length - kRecentOutputChars)
        : joined;
    emit(chunk);
  }

  void _attach(SSHSession session, int generation) {
    _session = session;
    _outSub = session.stdout
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(_receive);
    _errSub = session.stderr
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(_receive);
    terminal.onOutput = (data) => _write(filter.apply(data), 'human');
    terminal.onResize = (width, height, pixelWidth, pixelHeight) {
      _resizeTimer?.cancel();
      _resizeTimer = Timer(kSshResizeDebounce, () {
        session.resizeTerminal(width, height, pixelWidth, pixelHeight);
      });
    };
    _connectedAt = DateTime.now();
    if (_hasConnected) _separator();
    _hasConnected = true;
    final via = _tmux ? ' (tmux)' : '';
    logger.event(
      'session',
      task == null
          ? 'connected as ${profile.username}$via'
          : 'running ${task!.fileName} as ${profile.username}$via',
    );
    setStatus(TerminalSessionStatus.running);
    _stableTimer = Timer(kStableAfter, () {
      if (generation != _generation) return;
      _backoff.reset();
      _recovering = false;
    });
    if (_tmux) _startWatchdog(generation);
    unawaited(_watch(session, generation));
  }

  void _startWatchdog(int generation) {
    _watchdog?.cancel();
    _probeFailures = 0;
    _watchdog = Timer.periodic(
      kWatchdogInterval,
      (_) => unawaited(_probe(generation)),
    );
  }

  Future<void> _probe(int generation) async {
    if (_probing ||
        inBackground ||
        generation != _generation ||
        status != TerminalSessionStatus.running) {
      return;
    }
    final connection = _connection;
    if (connection == null) return;
    _probing = true;
    try {
      final alive = await connection.isAlive(timeout: kProbeTimeout);
      if (generation != _generation || inBackground) return;
      if (alive) {
        _probeFailures = 0;
        return;
      }
      _probeFailures++;
      logger.event(
        'session',
        'connection check failed',
        detail: '$_probeFailures of $kProbeFailuresToDrop',
      );
      if (_probeFailures >= kProbeFailuresToDrop) {
        _reconnect('no answer to the keep-alive checks');
      }
    } finally {
      _probing = false;
    }
  }

  /// Says on the screen why a tmux connection was closed, and what the person
  /// can do about it.
  void _explainTmuxExit() {
    final exit = parseTmuxExit(_recent);
    final text = switch (exit?.kind) {
      TmuxExitKind.detached => tr(
          '[tmux 已脱离，服务器上的程序仍在运行。原因可能是：按了 Ctrl+B 再按 d；或另一个标签/设备接入了同一个会话，把这里挤下线。点右上角刷新可重新接入（会把正在用这个会话的其它客户端挤下线）]',
          '[tmux detached; what runs on the server is still running. Either Ctrl+B then d was pressed, or another tab or device attached to the same session and pushed this one out. Tap refresh to attach again (that pushes out any other client using the session)]',
        ),
      TmuxExitKind.exited => tr(
          '[tmux 会话已结束：里面的程序都退出了，所以不会自动重连]',
          '[The tmux session has ended: everything in it exited, so there is no automatic reconnect]',
        ),
      TmuxExitKind.serverLost => tr(
          '[服务器上的 tmux 进程没了（被杀、内存不足或服务器重启），里面的程序也一起结束了。点刷新会新建会话]',
          '[The tmux server on the machine is gone (killed, out of memory or restarted), and what ran in it too. Refresh starts a new session]',
        ),
      TmuxExitKind.terminated => tr(
          '[tmux 客户端被终止。点刷新重新接入]',
          '[The tmux client was terminated. Tap refresh to attach again]',
        ),
      TmuxExitKind.notFound => tr(
          '[要接回的 tmux 会话已不存在（里面的程序已经结束）。点刷新会重新开始]',
          '[The tmux session to attach to no longer exists (what ran in it has ended). Refresh starts over]',
        ),
      null => tr(
          '[连接被关闭，没有看到 tmux 的退出信息；服务器上的会话可能还在，点刷新重新接入]',
          '[The connection was closed without a message from tmux; the session may still be on the server, tap refresh to attach again]',
        ),
    };
    info(text);
    logger.event('session', 'tmux exit', detail: exit?.kind.name ?? 'no message');
  }

  Future<void> _watch(SSHSession session, int generation) async {
    Object? failure;
    try {
      await session.done;
    } catch (e) {
      // The connection dropped; handled below like a normal exit.
      failure = e;
    }
    if (generation != _generation) return;
    final connectedAt = _connectedAt;
    final seconds = connectedAt == null
        ? null
        : DateTime.now().difference(connectedAt).inSeconds;
    info(tr('[会话已结束]', '[Session ended]'));
    logger.event(
      'session',
      'ended',
      detail: '${failure == null ? 'remote closed' : 'error: ${safeErrorKind(failure)}'}'
          '${seconds == null ? '' : ' after ${seconds}s'}',
    );
    setStatus(TerminalSessionStatus.closed, 'ended');
    if (failure == null) {
      _recovering = false;
      if (_tmux) _explainTmuxExit();
    }
    // A script run outside tmux is over when its connection is.
    if (task != null && !_tmux) return;
    if (droppedWhileAway) {
      // Lost while the app was away. Reconnecting while it is still in the
      // background does not work (the system freezes it again), so that waits
      // for the app to come back; once per time away.
      if (inBackground) {
        _reconnectWhenBack = true;
      } else if (_autoReconnectEpisode != backgroundEpisode) {
        _autoReconnectEpisode = backgroundEpisode;
        _reconnect('ended while the app was away');
      }
      return;
    }
    // Broken by an error while the app was in use. With tmux nothing is lost
    // by connecting again, so it happens on its own; without tmux the shell
    // and what ran in it are gone and the person decides.
    if (failure != null && _tmux) {
      _recovering = true;
      _scheduleRetry();
    }
  }

  /// Connects again at once; further attempts, if it fails, follow the
  /// backoff.
  void _reconnect(String reason) {
    _recovering = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    info(
      tr(
        '[连接已失效，正在重新连接…]',
        '[The connection is gone, reconnecting…]',
      ),
    );
    logger.event('session', 'reconnect', detail: reason);
    _autoAttempt = true;
    unawaited(start());
  }

  void _scheduleRetry() {
    final delay = _backoff.next();
    if (delay == null) {
      _recovering = false;
      info(
        tr(
          '[自动重连已停止（试了 ${_backoff.attempts} 次），点右上角刷新手动重连]',
          '[Automatic reconnect stopped after ${_backoff.attempts} attempts; tap refresh to reconnect]',
        ),
      );
      logger.event(
        'session',
        'auto reconnect gave up',
        detail: '${_backoff.attempts} attempts',
      );
      return;
    }
    final seconds = (delay.inMilliseconds / 1000).ceil();
    info(
      tr(
        '[$seconds 秒后重新连接（第 ${_backoff.attempts} 次）…]',
        '[Reconnecting in ${seconds}s (attempt ${_backoff.attempts})…]',
      ),
    );
    final generation = _generation;
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      if (generation != _generation) return;
      _autoAttempt = true;
      unawaited(start());
    });
  }

  /// The app is in front again after [away]. A connection that ended meanwhile
  /// is replaced; one that still looks open is asked whether it is alive, since
  /// a connection that went silent while the app was frozen never reports that
  /// it is gone.
  @override
  Future<void> onForeground(Duration away) async {
    if (task != null && !_tmux) return;
    try {
      if (_reconnectWhenBack) {
        _autoReconnectEpisode = backgroundEpisode;
        _reconnect('ended while the app was in the background');
        return;
      }
      if (status != TerminalSessionStatus.running || away < kProbeAfterAway) {
        return;
      }
      final connection = _connection;
      if (connection == null) return;
      final generation = _generation;
      final alive = await connection.isAlive();
      // Something else (a manual restart, the connection ending) got there first.
      if (generation != _generation || status != TerminalSessionStatus.running) {
        return;
      }
      if (alive) {
        logger.event(
          'session',
          'connection checked',
          detail: 'alive after ${away.inSeconds}s away',
        );
        return;
      }
      _autoReconnectEpisode = backgroundEpisode;
      _reconnect('no answer after ${away.inSeconds}s away');
    } catch (e) {
      logger.event(
        'session',
        'connection check failed',
        detail: safeErrorKind(e),
      );
    }
  }

  void _write(String data, String actor) {
    final session = _session;
    if (session == null) return;
    logger.feedInput(data, actor: actor);
    session.write(utf8.encoder.convert(data));
  }

  @override
  void sendText(String text, {String actor = 'human'}) => _write(text, actor);

  @override
  void interrupt() => _write('\x03', 'human');

  @override
  Future<void> close() async {
    final wasAlive = isAlive;
    _generation++;
    _recovering = false;
    _autoAttempt = false;
    _backoff.reset();
    _retryTimer?.cancel();
    _retryTimer = null;
    await _teardown();
    if (wasAlive) logger.event('session', 'closed');
    setStatus(TerminalSessionStatus.closed);
  }
}
