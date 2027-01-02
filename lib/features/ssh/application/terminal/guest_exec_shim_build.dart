import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'debian_shell_bridge.dart';
import 'guest_exec_shim.dart';

/// Compiler runs per build: in proot about one process start in eleven fails
/// (the loader exits with code 182), and one gcc run starts several.
const int kShimBuildAttempts = 10;

/// Starts of the whole shell when it dies before it can report anything.
const int kShimShellStarts = 5;

const String _marker = '@pyrunner-shim:';

/// The shell script that builds [source] into [library]. The library appears
/// only when complete, because a half-written one would be preloaded.
String shimBuildScript({
  String source = GuestExecShim.guestSourcePath,
  String library = GuestExecShim.guestLibraryPath,
}) =>
    '''
if ! command -v gcc >/dev/null 2>&1; then echo "${_marker}nogcc"; exit 3; fi
n=0
while [ \$n -lt $kShimBuildAttempts ]; do
  n=\$((n+1))
  echo "${_marker}attempt \$n"
  if gcc -shared -fPIC -O2 -o $library.new $source -ldl && mv -f $library.new $library; then
    echo "${_marker}ok"
    exit 0
  fi
  sleep 1
done
rm -f $library.new
echo "${_marker}failed"
exit 4
''';

enum ShimBuildStatus { building, done, noGcc, failed, busy }

class ShimBuildProgress {
  const ShimBuildProgress(this.status, {this.attempt = 0, this.detail = ''});

  final ShimBuildStatus status;

  /// The compiler run in progress, 0 while the shell is starting.
  final int attempt;

  /// The last lines of compiler output, when the build failed.
  final String detail;
}

/// Builds the exec library without a terminal and reports how far it is.
class GuestExecShimBuilder {
  GuestExecShimBuilder({
    DebianShellBridge bridge = const DebianShellBridge(),
  }) : _bridge = bridge;

  final DebianShellBridge _bridge;

  static bool _busy = false;

  Future<void> build(void Function(ShimBuildProgress) onProgress) async {
    if (_busy) {
      onProgress(const ShimBuildProgress(ShimBuildStatus.busy));
      return;
    }
    _busy = true;
    final tail = <String>[];
    var attempt = 0;
    void keep(String line) {
      tail.add(line);
      if (tail.length > 20) tail.removeAt(0);
    }

    try {
      onProgress(const ShimBuildProgress(ShimBuildStatus.building));
      for (var start = 0; start < kShimShellStarts; start++) {
        ShimBuildStatus? result;
        final launch = await _bridge.prepare();
        try {
          final command = launch.scriptCommand(shimBuildScript());
          final process = await Process.start(
            command.first,
            command.sublist(1),
            environment: launch.environment,
            includeParentEnvironment: false,
          );
          Future<void> read(Stream<List<int>> stream) => stream
              .transform(const Utf8Decoder(allowMalformed: true))
              .transform(const LineSplitter())
              .forEach((line) {
                if (!line.startsWith(_marker)) {
                  keep(line);
                  return;
                }
                final event = line.substring(_marker.length);
                if (event == 'ok') result = ShimBuildStatus.done;
                if (event == 'nogcc') result = ShimBuildStatus.noGcc;
                if (event == 'failed') result = ShimBuildStatus.failed;
                if (event.startsWith('attempt ')) {
                  attempt = int.tryParse(event.substring(8)) ?? attempt;
                  onProgress(
                    ShimBuildProgress(
                      ShimBuildStatus.building,
                      attempt: attempt,
                    ),
                  );
                }
              });
          unawaited(process.stdin.close().catchError((Object _) => null));
          final code =
              await Future.wait<void>([
                read(process.stdout),
                read(process.stderr),
              ]).then((_) => process.exitCode).timeout(
                const Duration(minutes: 5),
                onTimeout: () {
                  process.kill(ProcessSignal.sigkill);
                  throw TimeoutException('shim build');
                },
              );
          if (result == null) keep('shell exit code $code');
        } finally {
          await _bridge.release(launch.tempDir);
        }
        final status = result;
        if (status != null) {
          onProgress(
            ShimBuildProgress(
              status,
              attempt: attempt,
              detail: status == ShimBuildStatus.failed ? tail.join('\n') : '',
            ),
          );
          return;
        }
      }
      onProgress(
        ShimBuildProgress(ShimBuildStatus.failed, detail: tail.join('\n')),
      );
    } catch (e) {
      keep('$e');
      onProgress(
        ShimBuildProgress(ShimBuildStatus.failed, detail: tail.join('\n')),
      );
    } finally {
      _busy = false;
    }
  }
}
