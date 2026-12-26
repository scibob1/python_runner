import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/pyrun_command.dart';

void main() {
  test('passes the arguments on to the warm client', () {
    final script = PyrunCommand.script('/data/files');
    expect(script, startsWith('#!/bin/sh\n'));
    expect(
      script,
      endsWith(
        "'/data/files/python_hooks/pyrunner_warm_client.py' "
        "file --socket '/data/files/w/s' \"\$@\"\n",
      ),
    );
  });
}
