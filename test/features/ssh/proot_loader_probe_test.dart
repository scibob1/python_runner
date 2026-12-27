import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/debian_shell_support.dart';
import 'package:python_runner/features/ssh/application/terminal/proot_loader_probe.dart';

void main() {
  test('keeps the calls of the process that left with exit 182', () {
    final trace = ProotTraceCollector(keepPerProcess: 3)
      ..add('proot info: vpid 2: sysenter start: openat(0x1) = 0x0')
      ..add('proot info: vpid 2: exited with status 0')
      ..add('proot info: vpid 3: sysenter start: openat(0x2) = 0x0')
      ..add('proot info: vpid 3: sysexit end: openat(0x2) = 0xfffffff2')
      ..add('proot info: vpid 1: sysenter start: wait4(0x0) = 0x0')
      ..add('proot info: vpid 3: sysenter start: exit(0xb6, 0x0) = 0x0')
      ..add('proot info: vpid 3: exited with status 182')
      ..add('proot info: vpid 1: sysexit end: wait4(0x0) = 0x3');
    expect(trace.failed, hasLength(4));
    expect(trace.failed!.every((line) => line.contains('vpid 3:')), isTrue);
    expect(trace.failed![1], contains('0xfffffff2'));
  });

  test('reports no failure for processes that ended normally', () {
    final trace = ProotTraceCollector()
      ..add('proot info: pid 9: exited with status 0');
    expect(trace.failed, isNull);
  });

  test('counts failures by exit code', () {
    final round = ProbeRound()
      ..addOutput('PROBE-FAIL 3 182')
      ..addOutput('PROBE-FAIL 7 182')
      ..addOutput('something else')
      ..addOutput('PROBE-DONE 10 2');
    expect(round.describe(), 'runs=10 failures=2 [182×2]');
  });

  test('keeps the first failed mapping and counts what fixed it', () {
    final round = ProbeRound()
      ..addError('PRLOADER-FAIL addr=1')
      ..addError('3000000000-3000001000 r-xp')
      ..addError('PRLOADER-FIXED copy')
      ..addError('PRLOADER-FAIL addr=2')
      ..addError('PRLOADER-FIXED copy')
      ..addOutput('PROBE-DONE 4 0');
    expect(round.diagnostic, hasLength(3));
    expect(round.describe(), 'runs=4 failures=0 fixed: copy×2');
  });

  test('a round runs the script in the guest shell', () async {
    const launch = DebianShellLaunch(
      command: <String>['/usr/bin/env', '/bin/sh', '-i'],
      environment: <String, String>{'PATH': '/usr/bin:/bin'},
      tempDir: '',
      shell: '/bin/sh',
      compatMode: true,
    );
    final round = await runProbeRound(launch, probeScript(3));
    expect(round.finished, isTrue);
    expect(round.runs, 3);
    expect(round.failureCount, 0);
    expect(round.exitCode, 0);
  }, skip: !Platform.isLinux);
}
