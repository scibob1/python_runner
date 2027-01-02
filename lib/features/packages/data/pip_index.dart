import 'dart:convert';
import 'dart:io';

import 'pip_search.dart';
import 'pip_sources.dart';
import 'pip_versions.dart';

/// 索引页（PEP 503）里的一个安装文件。
class IndexFile {
  const IndexFile(this.version, this.requiresPython);

  final String version;
  final String requiresPython;
}

String _unescape(String text) => text
    .replaceAll('&gt;', '>')
    .replaceAll('&lt;', '<')
    .replaceAll('&amp;', '&');

String? _fileVersion(String file) {
  if (file.endsWith('.whl')) {
    final parts = file.split('-');
    return parts.length >= 5 ? parts[1] : null;
  }
  for (final suffix in const ['.tar.gz', '.zip', '.tar.bz2']) {
    if (!file.endsWith(suffix)) continue;
    final stem = file.substring(0, file.length - suffix.length);
    final dash = stem.lastIndexOf('-');
    return dash < 0 ? null : stem.substring(dash + 1);
  }
  return null;
}

/// 撤回（yanked）的文件不算。
List<IndexFile> parseIndexPage(String html) {
  final files = <IndexFile>[];
  final anchors = RegExp(r'<a\s([^>]*)>([^<]+)</a>', caseSensitive: false);
  final requires = RegExp(r'data-requires-python="([^"]*)"');
  for (final match in anchors.allMatches(html)) {
    final attributes = match.group(1)!;
    if (attributes.contains('data-yanked')) continue;
    final version = _fileVersion(match.group(2)!.trim());
    if (version == null) continue;
    files.add(
      IndexFile(
        version,
        _unescape(requires.firstMatch(attributes)?.group(1) ?? ''),
      ),
    );
  }
  return files;
}

bool _isPrerelease(String version) =>
    RegExp(r'\d[._-]?(a|b|rc|dev|alpha|beta|pre)\d*', caseSensitive: false)
        .hasMatch(version.split('+').first);

/// 最新版取接受 [python] 的最新正式版；没有正式版时取最新的一个。
PypiProject? projectFromIndex(
  String name,
  List<IndexFile> files, {
  String python = '',
  String summary = '',
}) {
  if (files.isEmpty) return null;
  final requires = <String, String>{
    for (final file in files) file.version: file.requiresPython,
  };
  final versions = requires.keys.toList()
    ..sort((a, b) {
      if (isNewerVersion(a, b)) return -1;
      return isNewerVersion(b, a) ? 1 : b.compareTo(a);
    });
  final latest = versions.firstWhere(
    (v) => !_isPrerelease(v) && acceptsPython(requires[v]!, python),
    orElse: () => versions.first,
  );
  return PypiProject(
    name: name,
    summary: summary,
    latest: latest,
    requiresPython: requires[latest]!,
    versions: versions,
  );
}

/// 官方源和 torch CPU 源用 PyPI 的 JSON 接口，其余源读它自己的索引页。
bool usesPypiApi(String indexUrl) =>
    indexUrl == officialIndexUrl || indexUrl == torchCpuIndexUrl;

Future<PypiProject?> _fromIndex(
  String indexUrl,
  String name,
  String python,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'pip/25.0';
  try {
    final base = indexUrl.endsWith('/') ? indexUrl : '$indexUrl/';
    final request = await client.getUrl(
      Uri.parse('$base${normalizePipName(name)}/'),
    );
    request.headers.set(HttpHeaders.acceptHeader, 'text/html');
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode == 404) {
      await response.drain<void>();
      return null;
    }
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final html = await response
        .transform(const Utf8Decoder(allowMalformed: true))
        .join()
        .timeout(const Duration(seconds: 60));
    return projectFromIndex(
      normalizePipName(name),
      parseIndexPage(html),
      python: python,
    );
  } finally {
    client.close(force: true);
  }
}

/// 按当前源查一个包。非 PyPI 接口的源只有版本信息，简介尽量从 pypi.org 补。
Future<PypiProject?> fetchProject(String indexUrl, String name) async {
  if (usesPypiApi(indexUrl)) return fetchPypiProject(name);
  final project = await _fromIndex(indexUrl, name, '');
  if (project == null) return null;
  var summary = '';
  try {
    final official =
        await fetchPypiProject(name).timeout(const Duration(seconds: 5));
    summary = official?.summary ?? '';
  } catch (_) {
    // 私有包或连不上 pypi.org 时没有简介。
  }
  return PypiProject(
    name: project.name,
    summary: summary,
    latest: project.latest,
    requiresPython: project.requiresPython,
    versions: project.versions,
  );
}

/// 按当前源查最新版。
Future<PypiLatest?> fetchLatest(
  String indexUrl,
  String name,
  String python,
) async {
  if (usesPypiApi(indexUrl)) return fetchPypiLatest(name);
  final project = await _fromIndex(indexUrl, name, python);
  return project == null
      ? null
      : PypiLatest(
          version: project.latest,
          requiresPython: project.requiresPython,
        );
}
