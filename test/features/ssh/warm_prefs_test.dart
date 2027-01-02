import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/warm_prefs.dart';

void main() {
  test('splits on commas and spaces and drops what is not a module name', () {
    expect(
      parsePreload('numpy, matplotlib.pyplot，sklearn numpy a-b 1x'),
      ['numpy', 'matplotlib.pyplot', 'sklearn'],
    );
  });

  test('lists packages, modules and extensions, not metadata', () {
    final dir = Directory.systemTemp.createTempSync('warm');
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final name in ['sklearn', 'numpy.libs', '__pycache__', 'x.dist-info']) {
      Directory('${dir.path}/$name').createSync();
    }
    for (final name in ['six.py', 'fast.cpython-311.so', 'README.txt']) {
      File('${dir.path}/$name').createSync();
    }
    expect(importableModules([dir]), ['fast', 'six', 'sklearn']);
  });
}
