import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/debian_files.dart';

void main() {
  test('copies never replace a file and links are not listed', () async {
    final temp = await Directory.systemTemp.createTemp('debian_files');
    try {
      final source = File('${temp.path}/a.txt')..writeAsStringSync('new');
      final dir = '${temp.path}/guest';
      final first = await copyWithoutOverwrite(source, dir, 'a.txt');
      final second = await copyWithoutOverwrite(source, dir, 'a.txt');
      expect(first.path, '$dir/a.txt');
      expect(second.path, '$dir/a (1).txt');

      Link('$dir/link').createSync('/etc');
      Directory('$dir/z').createSync();
      final names = (await listDebianDir(dir)).map((e) => e.name).toList();
      expect(names, ['z', 'a (1).txt', 'a.txt']);
    } finally {
      await temp.delete(recursive: true);
    }
  });
}
