import 'dart:io';

/// One file or folder in the Debian file system.
class DebianEntry {
  const DebianEntry(this.name, this.path, {required this.isDir, this.size = 0});

  final String name;

  /// The path on the phone.
  final String path;

  final bool isDir;
  final int size;
}

/// Folders first, then files, each by name. Symbolic links are left out: inside
/// Debian they point to guest paths, which on the phone lead somewhere else.
Future<List<DebianEntry>> listDebianDir(String dir) async {
  final entries = <DebianEntry>[];
  await for (final entity in Directory(dir).list(followLinks: false)) {
    final name = entity.path.substring(entity.path.lastIndexOf('/') + 1);
    if (entity is Directory) {
      entries.add(DebianEntry(name, entity.path, isDir: true));
    } else if (entity is File) {
      var size = 0;
      try {
        size = await entity.length();
      } on FileSystemException {
        // Unreadable; still listed.
      }
      entries.add(DebianEntry(name, entity.path, isDir: false, size: size));
    }
  }
  entries.sort((a, b) {
    if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
    return a.name.compareTo(b.name);
  });
  return entries;
}

/// Copies [source] into [dir] as [name] without replacing anything: a taken name
/// gets " (1)", " (2)" and so on. The file appears only when complete.
Future<File> copyWithoutOverwrite(File source, String dir, String name) async {
  await Directory(dir).create(recursive: true);
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final extension = dot > 0 ? name.substring(dot) : '';
  var target = '$dir/$name';
  var n = 0;
  while (await FileSystemEntity.type(target, followLinks: false) !=
      FileSystemEntityType.notFound) {
    n++;
    target = '$dir/$stem ($n)$extension';
  }
  final partial = File('$target.part');
  try {
    await source.copy(partial.path);
    return await partial.rename(target);
  } catch (_) {
    if (await partial.exists()) await partial.delete();
    rethrow;
  }
}
