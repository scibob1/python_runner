import 'dart:io';

import 'pip_search.dart';

final RegExp _identifier = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

/// `RECORD` 里列出的文件所属的顶层导入名。
Set<String> recordRoots(String record) {
  final roots = <String>{};
  for (final line in record.split('\n')) {
    final path = line.split(',').first.trim();
    if (path.isEmpty) continue;
    final parts = path.split('/');
    var root = parts.first;
    if (parts.length == 1) {
      if (!root.endsWith('.py') && !root.endsWith('.so')) continue;
      root = root.split('.').first;
    }
    if (_identifier.hasMatch(root)) roots.add(root);
  }
  return roots;
}

/// 预热 [package] 应导入哪些模块：有同名模块就只取它，否则取全部公开的。
List<String> preloadModules(String package, Iterable<String> roots) {
  final public = [
    for (final root in roots)
      if (!root.startsWith('_') &&
          !const {'test', 'tests', 'docs', 'examples'}.contains(root))
        root,
  ]..sort();
  final wanted = normalizePipName(package);
  final same = public.where((root) => normalizePipName(root) == wanted);
  return same.isNotEmpty ? [same.first] : public;
}

/// 在 [dirs] 里找 [package] 的元数据，返回要预热的模块；找不到返回空。
Future<List<String>> installedModules(
  String package,
  Iterable<Directory> dirs,
) async {
  final wanted = normalizePipName(package);
  for (final dir in dirs) {
    if (!await dir.exists()) continue;
    await for (final entry in dir.list()) {
      if (entry is! Directory) continue;
      final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (!name.endsWith('.dist-info') && !name.endsWith('.egg-info')) {
        continue;
      }
      final stem = name.substring(0, name.lastIndexOf('.'));
      if (normalizePipName(stem.split('-').first) != wanted) continue;
      final topLevel = File('${entry.path}/top_level.txt');
      if (await topLevel.exists()) {
        final roots = (await topLevel.readAsLines())
            .map((line) => line.trim())
            .where(_identifier.hasMatch);
        if (roots.isNotEmpty) return preloadModules(package, roots);
      }
      final record = File('${entry.path}/RECORD');
      if (await record.exists()) {
        return preloadModules(
          package,
          recordRoots(await record.readAsString()),
        );
      }
      return const [];
    }
  }
  return const [];
}

/// [preload] 里是否有 [modules] 中某个模块（或它的子模块）。
bool preloadContains(List<String> preload, List<String> modules) =>
    preload.any((entry) => modules.contains(entry.split('.').first));

List<String> addToPreload(List<String> preload, List<String> modules) =>
    {...preload, ...modules}.toList();

List<String> removeFromPreload(List<String> preload, List<String> modules) => [
      for (final entry in preload)
        if (!modules.contains(entry.split('.').first)) entry,
    ];
