import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/ssh_upload.dart';

class _Server implements UploadTarget {
  final Set<String> paths = <String>{};
  bool failWrite = false;

  @override
  Future<bool> exists(String path) async => paths.contains(path);

  @override
  Future<void> makeDir(String path) async => paths.add(path);

  @override
  Future<void> write(
    String path,
    Stream<Uint8List> data,
    void Function(int sent) onProgress,
  ) async {
    paths.add(path);
    if (failWrite) throw StateError('connection lost');
  }

  @override
  Future<void> rename(String from, String to) async {
    paths.remove(from);
    paths.add(to);
  }

  @override
  Future<void> remove(String path) async => paths.remove(path);
}

void main() {
  test('uploads never replace a file and leave no partial file', () async {
    final server = _Server();
    final dir = sftpDir('~/work/in/');
    expect(dir, 'work/in');
    await ensureRemoteDir(server, dir);

    Future<String> send() => uploadFile(
          server,
          dir,
          'a.py',
          const Stream<Uint8List>.empty(),
          (_) {},
        );
    expect(await send(), 'work/in/a.py');
    expect(await send(), 'work/in/a (1).py');

    server.failWrite = true;
    var failed = false;
    try {
      await send();
    } on StateError {
      failed = true;
    }
    expect(failed, true);
    expect(server.paths.length, 4);
  });
}
