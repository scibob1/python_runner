import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

/// The few file operations an upload needs on the server.
abstract class UploadTarget {
  Future<bool> exists(String path);
  Future<void> makeDir(String path);

  /// Creates [path], which must not exist, and fills it with [data].
  Future<void> write(
    String path,
    Stream<Uint8List> data,
    void Function(int sent) onProgress,
  );

  Future<void> rename(String from, String to);
  Future<void> remove(String path);
}

/// SFTP does not expand `~`, but resolves relative paths from the home folder.
String sftpDir(String dir) {
  var path = dir.trim();
  if (path == '~') return '.';
  if (path.startsWith('~/')) path = path.substring(2);
  while (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return path.isEmpty ? '.' : path;
}

/// Creates [dir] and any missing parent.
Future<void> ensureRemoteDir(UploadTarget target, String dir) async {
  if (dir == '.' || dir == '/') return;
  var path = dir.startsWith('/') ? '' : '.';
  for (final part in dir.split('/')) {
    if (part.isEmpty || part == '.') continue;
    path = '$path/$part';
    if (!await target.exists(path)) await target.makeDir(path);
  }
}

/// Uploads [data] into [dir] without replacing anything: a taken name gets
/// " (1)", " (2)" and so on. The file gets its name only when complete.
/// Returns the path used.
Future<String> uploadFile(
  UploadTarget target,
  String dir,
  String name,
  Stream<Uint8List> data,
  void Function(int sent) onProgress,
) async {
  final safe = name.replaceAll('/', '_');
  final dot = safe.lastIndexOf('.');
  final stem = dot > 0 ? safe.substring(0, dot) : safe;
  final extension = dot > 0 ? safe.substring(dot) : '';
  var path = '$dir/$safe';
  var n = 0;
  while (await target.exists(path)) {
    n++;
    path = '$dir/$stem ($n)$extension';
  }
  final partial = '$dir/.upload-${DateTime.now().microsecondsSinceEpoch}.part';
  try {
    await target.write(partial, data, onProgress);
    await target.rename(partial, path);
  } catch (_) {
    try {
      await target.remove(partial);
    } catch (_) {
      // The connection is probably gone; the first error matters.
    }
    rethrow;
  }
  return path;
}

class SftpUploadTarget implements UploadTarget {
  SftpUploadTarget(this._sftp);

  final SftpClient _sftp;

  @override
  Future<bool> exists(String path) async {
    try {
      await _sftp.stat(path, followLink: false);
      return true;
    } on SftpStatusError catch (e) {
      if (e.code == SftpStatusCode.noSuchFile) return false;
      rethrow;
    }
  }

  @override
  Future<void> makeDir(String path) => _sftp.mkdir(path);

  @override
  Future<void> write(
    String path,
    Stream<Uint8List> data,
    void Function(int sent) onProgress,
  ) async {
    final file = await _sftp.open(
      path,
      mode: SftpFileOpenMode.create |
          SftpFileOpenMode.write |
          SftpFileOpenMode.exclusive,
    );
    try {
      await file.write(data, onProgress: onProgress).done;
    } finally {
      await file.close();
    }
  }

  @override
  Future<void> rename(String from, String to) => _sftp.rename(from, to);

  @override
  Future<void> remove(String path) => _sftp.remove(path);
}
