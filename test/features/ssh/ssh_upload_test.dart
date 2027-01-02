import 'dart:io';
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
    expect(await send(), 'work/in/a_1.py');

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

  test('downloads never replace a file', () async {
    final temp = await Directory.systemTemp.createTemp('ssh_download');
    try {
      Future<File> save() =>
          saveDownload(Stream.value(<int>[1, 2]), temp.path, 'b');
      expect((await save()).path, '${temp.path}/b');
      expect((await save()).path, '${temp.path}/b_1');
      expect(temp.listSync().length, 2);
      expect(remoteParent('/root/a'), '/root');
      expect(remoteParent('/root'), '/');
    } finally {
      await temp.delete(recursive: true);
    }
  });
}
