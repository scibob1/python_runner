import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/packages/data/free_space.dart';

void main() {
  test('reads the available column of df', () {
    expect(
      parseDfAvailable(
        'Filesystem 1K-blocks Used Available Use% Mounted on\n'
        '/dev/block/dm-5\n 100 60 40 60% /data/user/0\n',
      ),
      40 * 1024,
    );
    expect(parseDfAvailable('df: not found'), isNull);
  });

  test('formats sizes', () {
    expect(formatBytes(3 * 1024 * 1024 * 1024), '3.0 GB');
    expect(formatBytes(5 * 1024 * 1024), '5 MB');
  });
}
