import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart' show SSHSession;

import '../../domain/ssh_profile.dart';
import '../ssh_command_builder.dart';
import '../ssh_connection.dart';
import '../ssh_profile_store.dart';
import 'terminal_locale.dart';
import 'terminal_session.dart';

/// Window size changes are sent to the server after this quiet time. The
/// on-screen keyboard resizes the terminal several times while it slides in,
/// and the remote shell redraws its prompt for every size it is told.
const Duration kSshResizeDebounce = Duration(milliseconds: 300);

/// After the app was away this long the connection is checked when it comes
/// back (the system freezes the app a few seconds after it leaves the screen).
const Duration kProbeAfterAway = Duration(seconds: 5);

/// A script that is uploaded and run instead of opening a login shell.
class SshRemoteTask {
  const SshRemoteTask({required this.fileName, required this.content});

  final String fileName;
  final String content;
}

/// A shell (or a remote script run) on an SSH host.
class SshSession extends TerminalSession {
  SshSession({required super.id, required this.profile, this.task})
      : super(
          kind: 'ssh',
          title: task == null
              ? profile.name
              : '${profile.name} · ${task.fileName}',
        );

  final SshProfile profile;
  final SshRemoteTask? task;

  SshConnection? _connection;
  SSHSession? _session;
  StreamSubscription<String>? _outSub;
  StreamSubscription<String>? _errSub;
  Timer? _resizeTimer;
  int _generation = 0;
  DateTime? _connectedAt;
  bool _hasConnected = false;
  int _autoReconnectEpisode = -1;
  bool _reconnectWhenBack = false;

  Future<void> _teardown() async {
    terminal.onOutput = null;
    terminal.onResize = null;
    _resizeTimer?.cancel();
    _resizeTimer = null;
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
    _reconnectWhenBack = false;
    setStatus(TerminalSessionStatus.connecting);
    await _teardown();
    if (generation != _generation) return;

    info(
      tr(
        '正在连接 ${profile.endpoint} …',
        'Connecting to ${profile.endpoint} …',
      ),
    );
    final connection = SshConnection(profile);
    try {
      final secrets = await SshProfileStore.instance.loadSecrets(profile.id);
      _connection = connection;
      await connection.connect(
        secrets: secrets,
        askPassword: () async => host?.askSecret(tr('输入密码', 'Password')),
        askPassphrase: () async =>
            host?.askSecret(tr('输入私钥口令', 'Key passphrase')),
        confirmHostKey: (prompt) async =>
            await host?.confirmHostKey(prompt) ?? false,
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
        session = await connection.openShell(cols, rows);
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
        info(tr('已取消', 'Cancelled'));
        logger.event('session', 'connection cancelled');
        setStatus(TerminalSessionStatus.failed, 'cancelled');
      }
    } catch (e) {
      connection.close();
      if (generation == _generation) {
        final message = _describe(e);
        error(message);
        logger.event('session', 'connection failed', detail: message);
        setStatus(TerminalSessionStatus.failed, message);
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

  void _attach(SSHSession session, int generation) {
    _session = session;
    _outSub = session.stdout
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(emit);
    _errSub = session.stderr
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(emit);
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
    logger.event(
      'session',
      task == null
          ? 'connected to ${profile.endpoint}'
          : 'running ${task!.fileName} on ${profile.endpoint}',
    );
    setStatus(TerminalSessionStatus.running);
    unawaited(_watch(session, generation));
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
      detail: '${failure == null ? 'remote closed' : 'error: $failure'}'
          '${seconds == null ? '' : ' after ${seconds}s'}',
    );
    setStatus(TerminalSessionStatus.closed, 'ended');
    if (task != null || !droppedWhileAway) return;
    // Lost while the app was away. Reconnecting while it is still in the
    // background does not work (the system freezes it again), so that waits
    // for the app to come back; once per time away.
    if (inBackground) {
      _reconnectWhenBack = true;
    } else if (_autoReconnectEpisode != backgroundEpisode) {
      _autoReconnectEpisode = backgroundEpisode;
      _reconnect('ended while the app was away');
    }
  }

  void _reconnect(String reason) {
    info(
      tr(
        '[连接已失效，正在重新连接…]',
        '[The connection is gone, reconnecting…]',
      ),
    );
    logger.event('session', 'reconnect', detail: reason);
    unawaited(start());
  }

  /// The app is in front again after [away]. A connection that ended meanwhile
  /// is replaced; one that still looks open is asked whether it is alive, since
  /// a connection that went silent while the app was frozen never reports that
  /// it is gone.
  @override
  Future<void> onForeground(Duration away) async {
    if (task != null) return;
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
      logger.event('session', 'connection check failed', detail: '$e');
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
    await _teardown();
    if (wasAlive) logger.event('session', 'closed');
    setStatus(TerminalSessionStatus.closed);
  }
}
