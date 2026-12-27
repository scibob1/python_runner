import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'debian_shell_support.dart';

/// Finds out why proot's loader now and then ends a program with exit 182.
///
/// The loader says nothing when it gives up, so the probe runs a small program
/// many times in one proot, first quietly (how often it fails) and then with
/// PROOT_VERBOSE, keeping the system calls of the first process that failed.
const int prootLoaderExitCode = 182;

/// The loader of tool/build_proot_loader.py, packed next to libproot.so. It
/// tries other ways when a mapping fails and says so on stderr.
const String retryLoaderName = 'libprootloader_log.so';

String retryLoaderPath(DebianShellLaunch launch) =>
    '${File(launch.executable).parent.path}/$retryLoaderName';

/// The guest script: [runs] starts of `ls`, one line per failure and a total.
String probeScript(int runs, {bool stopAtFirstFailure = false}) =>
    'i=0; f=0; while [ \$i -lt $runs ]; do i=\$((i+1)); '
    '/bin/ls / >/dev/null; r=\$?; '
    'if [ \$r -ne 0 ]; then f=\$((f+1)); echo "PROBE-FAIL \$i \$r"; '
    '${stopAtFirstFailure ? 'break; ' : ''}fi; done; '
    'echo "PROBE-DONE \$i \$f"';

/// Picks the lines of the first failing process out of proot's verbose output.
class ProotTraceCollector {
  ProotTraceCollector({this.keepPerProcess = 120, this.keepTail = 60});

  final int keepPerProcess;
  final int keepTail;

  static final RegExp _pid = RegExp(r'\bv?pid (\d+):');
  static final RegExp _exited = RegExp(r'exited with status (\d+)');
  // The loader leaves with exit(182).
  static final RegExp _loaderExit = RegExp(r'\bexit(?:_group)?\(0xb6,');

  final Map<String, Queue<String>> _byPid = <String, Queue<String>>{};
  final Queue<String> _tail = Queue<String>();
  String? _lastPid;
  String? _failedPid;
  List<String>? _failed;
  int _afterFailure = 0;

  /// The calls of the failed process, or null when none was recognised.
  List<String>? get failed => _failed;

  /// The last lines of all processes, for output in an unknown format.
  List<String> get tail => _tail.toList();

  void add(String line) {
    _push(_tail, line, keepTail);
    final pid = _pid.firstMatch(line)?.group(1) ?? _lastPid;
    if (pid == null) return;
    _lastPid = pid;
    if (_failed != null) {
      // A few more lines of the same process show the result of the exit.
      if (pid == _failedPid && _afterFailure < 5) {
        _failed!.add(line);
        _afterFailure++;
      }
      return;
    }
    final lines = _byPid[pid] ??= Queue<String>();
    _push(lines, line, keepPerProcess);
    final status = _exited.firstMatch(line)?.group(1);
    if (_loaderExit.hasMatch(line) || status == '$prootLoaderExitCode') {
      _failedPid = pid;
      _failed = lines.toList();
      _byPid.clear();
    } else if (status != null) {
      _byPid.remove(pid);
    }
  }

  static void _push(Queue<String> queue, String line, int limit) {
    queue.addLast(line.length > 300 ? line.substring(0, 300) : line);
    if (queue.length > limit) queue.removeFirst();
  }
}

/// What one round of the probe saw.
class ProbeRound {
  ProbeRound();

  int runs = 0;
  final Map<int, int> failures = <int, int>{};
  bool finished = false;
  int? exitCode;

  /// Failed mappings that the loader got around, by the way that worked.
  final Map<String, int> fixes = <String, int>{};

  /// What the loader said about the first mapping that failed.
  final List<String> diagnostic = <String>[];
  bool _collecting = false;

  static final RegExp _fixed = RegExp(r'PRLOADER-FIXED (\w+)');

  void addError(String line) {
    if (line.contains('PRLOADER-FAIL') && diagnostic.isEmpty) {
      _collecting = true;
    }
    if (_collecting && diagnostic.length < 150) diagnostic.add(line);
    final how = _fixed.firstMatch(line)?.group(1);
    if (how != null) fixes[how] = (fixes[how] ?? 0) + 1;
    if (how != null || line.contains('PRLOADER-GIVEUP')) _collecting = false;
  }

  int get failureCount => failures.values.fold(0, (a, b) => a + b);

  void addOutput(String line) {
    final parts = line.trim().split(' ');
    if (parts.length != 3) return;
    final a = int.tryParse(parts[1]);
    final b = int.tryParse(parts[2]);
    if (a == null || b == null) return;
    if (parts[0] == 'PROBE-FAIL') {
      if (a > runs) runs = a;
      failures[b] = (failures[b] ?? 0) + 1;
    } else if (parts[0] == 'PROBE-DONE') {
      runs = a;
      finished = true;
    }
  }

  String describe() {
    final codes = failures.entries.map((e) => '${e.key}×${e.value}').join(', ');
    final end = finished
        ? ''
        : ' (not finished, proot exit ${exitCode ?? 'killed: time limit'})';
    return 'runs=$runs failures=$failureCount'
        '${codes.isEmpty ? '' : ' [$codes]'}'
        '${fixes.isEmpty ? '' : ' fixed: ${fixes.entries.map((e) => '${e.key}×${e.value}').join(', ')}'}'
        '$end';
  }
}

/// Runs one round with the command and environment of [launch].
Future<ProbeRound> runProbeRound(
  DebianShellLaunch launch,
  String script, {
  int? verbose,
  String? loader,
  void Function(String line)? onTrace,
  Duration limit = const Duration(minutes: 3),
}) async {
  final environment = <String, String>{...launch.environment}
    ..remove('PROOT_VERBOSE');
  if (verbose != null) environment['PROOT_VERBOSE'] = '$verbose';
  if (loader != null) environment['PROOT_LOADER'] = loader;
  final command = launch.scriptCommand(script);
  final process = await Process.start(
    command.first,
    command.sublist(1),
    environment: environment,
    includeParentEnvironment: false,
  );
  final round = ProbeRound();
  var timedOut = false;
  final timer = Timer(limit, () {
    timedOut = true;
    process.kill(ProcessSignal.sigkill);
  });
  Future<void> read(Stream<List<int>> stream, void Function(String) use) =>
      stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .forEach(use);
  try {
    await process.stdin.close();
    await Future.wait(<Future<void>>[
      read(process.stdout, round.addOutput),
      read(process.stderr, (line) {
        round.addError(line);
        onTrace?.call(line);
      }),
    ]);
    final code = await process.exitCode;
    round.exitCode = timedOut ? null : code;
  } finally {
    timer.cancel();
  }
  return round;
}

/// The text to copy out of the probe page. [fallback] is null without that loader;
/// [traced] is null when there was nothing left to trace.
String probeReport({
  required bool compatMode,
  required ProbeRound quiet,
  required ProbeRound? fallback,
  required ProbeRound? traced,
  required ProotTraceCollector trace,
}) {
  final out = StringBuffer()
    ..writeln('proot loader probe (compat=$compatMode)')
    ..writeln('original loader: ${quiet.describe()}')
    ..writeln('fallback loader: ${fallback?.describe() ?? 'not in this APK'}');
  if (fallback != null && fallback.diagnostic.isNotEmpty) {
    out.writeln('--- first failed mapping ---');
    fallback.diagnostic.forEach(out.writeln);
  }
  if (traced == null) return out.toString();
  out.writeln('traced: ${traced.describe()}');
  final failed = trace.failed;
  if (failed != null) {
    out.writeln('--- failed process ---');
    failed.forEach(out.writeln);
  } else if (traced.failureCount > 0 || !traced.finished) {
    out.writeln('--- not recognised, last lines ---');
    trace.tail.forEach(out.writeln);
  } else {
    out.writeln('no failure while tracing; run the probe again');
  }
  return out.toString();
}
