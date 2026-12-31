import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'pip_versions.dart';

/// PEP 503 归一化名称。
String normalizePipName(String name) =>
    name.trim().toLowerCase().replaceAll(RegExp(r'[-_.]+'), '-');

/// 索引页一行里的包名（已归一化）；这一行不是链接时返回 null。
String? indexLineName(String line) {
  final match = RegExp(r'>([^<>]+)</a>').firstMatch(line);
  return match == null ? null : normalizePipName(match.group(1)!);
}

/// 在“每行一个名称”的文本里找：完全相同、开头匹配、包含，组内短的在前。
List<String> searchNames(String names, String query, {int limit = 50}) {
  final wanted = normalizePipName(query);
  if (wanted.isEmpty) return const [];
  final hits = <String>[];
  var at = names.indexOf(wanted);
  while (at >= 0) {
    final start = at == 0 ? 0 : names.lastIndexOf('\n', at - 1) + 1;
    var end = names.indexOf('\n', at);
    if (end < 0) end = names.length;
    hits.add(names.substring(start, end));
    at = names.indexOf(wanted, end);
  }
  int rank(String name) =>
      name == wanted ? 0 : (name.startsWith(wanted) ? 1 : 2);
  hits.sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    if (byRank != 0) return byRank;
    final byLength = a.length.compareTo(b.length);
    return byLength != 0 ? byLength : a.compareTo(b);
  });
  return hits.take(limit).toList();
}

/// 在后台线程读缓存文件并匹配。
Future<List<String>> searchNameFile(String path, String query) =>
    Isolate.run(() => searchNames(File(path).readAsStringSync(), query));

/// 在后台线程下载源的索引页，只把包名写进 [path]；返回名称个数。
Future<int> downloadNameIndex(String indexUrl, String path) =>
    Isolate.run(() => _download(indexUrl, path));

Future<int> _download(String indexUrl, String path) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'pip/25.0';
  final temp = File('$path.part');
  IOSink? sink;
  try {
    final base = indexUrl.endsWith('/') ? indexUrl : '$indexUrl/';
    final request = await client.getUrl(Uri.parse(base));
    request.headers.set(HttpHeaders.acceptHeader, 'text/html');
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    sink = temp.openWrite();
    var count = 0;
    final lines = response
        .timeout(const Duration(seconds: 60))
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    await for (final line in lines) {
      final name = indexLineName(line);
      if (name == null) continue;
      sink.writeln(name);
      count++;
    }
    await sink.close();
    sink = null;
    if (count == 0) throw const HttpException('索引页里没有包名');
    await temp.rename(path);
    return count;
  } finally {
    await sink?.close();
    if (temp.existsSync()) temp.deleteSync();
    client.close(force: true);
  }
}

class PypiProject {
  const PypiProject({
    required this.name,
    required this.summary,
    required this.latest,
    required this.requiresPython,
    required this.versions,
  });

  final String name;
  final String summary;
  final String latest;
  final String requiresPython;

  /// 新版在前。
  final List<String> versions;

  factory PypiProject.fromJson(Map<String, dynamic> json) {
    final info = json['info'] as Map<String, dynamic>;
    final releases = json['releases'] as Map<String, dynamic>? ?? const {};
    final versions = [
      for (final entry in releases.entries)
        if ((entry.value as List)
            .any((file) => (file as Map)['yanked'] != true))
          entry.key,
    ]..sort((a, b) {
        if (isNewerVersion(a, b)) return -1;
        return isNewerVersion(b, a) ? 1 : b.compareTo(a);
      });
    return PypiProject(
      name: info['name']?.toString() ?? '',
      summary: info['summary']?.toString() ?? '',
      latest: info['version']?.toString() ?? '',
      requiresPython: info['requires_python']?.toString() ?? '',
      versions: versions,
    );
  }
}

/// 按准确名称查 PyPI；没有这个包返回 null。
Future<PypiProject?> fetchPypiProject(String name) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.getUrl(
      Uri.https('pypi.org', '/pypi/${normalizePipName(name)}/json'),
    );
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode == 404) {
      await response.drain<void>();
      return null;
    }
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 60));
    return PypiProject.fromJson(jsonDecode(body) as Map<String, dynamic>);
  } finally {
    client.close(force: true);
  }
}
