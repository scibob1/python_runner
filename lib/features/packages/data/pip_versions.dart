import 'dart:convert';
import 'dart:io';

/// PyPI 上某个包的最新稳定版。
class PypiLatest {
  const PypiLatest({required this.version, this.requiresPython = ''});

  final String version;
  final String requiresPython;
}

final _versionPattern = RegExp(
  r'^v?(\d+(?:\.\d+)*)(?:[._-]?(a|b|rc|alpha|beta|pre|preview)\.?(\d*))?'
  r'(?:[._-]?post\.?(\d*))?(?:[._-]?dev\.?(\d*))?(?:\+.*)?$',
  caseSensitive: false,
);

List<int>? _versionKey(String version) {
  final match = _versionPattern.firstMatch(version.trim());
  if (match == null) return null;
  final release = match.group(1)!.split('.').map(int.parse).toList();
  while (release.length < 6) {
    release.add(0);
  }
  final tag = match.group(2)?.toLowerCase();
  final dev = match.group(5);
  final post = match.group(4);
  final int stage;
  if (tag != null) {
    stage = switch (tag) { 'a' || 'alpha' => 1, 'b' || 'beta' => 2, _ => 3 };
  } else {
    stage = dev != null && post == null ? 0 : 4;
  }
  return [
    ...release.take(6),
    stage,
    int.tryParse(match.group(3) ?? '') ?? 0,
    post == null ? 0 : (int.tryParse(post) ?? 0) + 1,
    dev == null ? 1 : 0,
  ];
}

/// [latest] 是否比 [current] 新。任一版本号看不懂时返回 false。
bool isNewerVersion(String latest, String current) {
  final a = _versionKey(latest);
  final b = _versionKey(current);
  if (a == null || b == null) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

/// 带 `+cpu` 这类本地版本号的包来自其他源，不能拿 PyPI 的版本去替换。
bool isFromOtherIndex(String version) => version.contains('+');

int _compareRelease(List<int> a, List<int> b) {
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

/// `requires_python` 是否接受 [python]（如 `3.11.2`）。看不懂的条件按接受处理。
bool acceptsPython(String requiresPython, String python) {
  final current = python.split('.').map(int.tryParse).whereType<int>().toList();
  if (current.isEmpty) return true;
  for (final clause in requiresPython.split(',')) {
    final match = RegExp(r'^\s*(>=|<=|==|!=|~=|>|<)\s*(\d+(?:\.\d+)*)(\.\*)?\s*$')
        .firstMatch(clause);
    if (match == null) continue;
    final op = match.group(1)!;
    final wanted = match.group(2)!.split('.').map(int.parse).toList();
    final wildcard = match.group(3) != null;
    final compared = wildcard
        ? _compareRelease(current.take(wanted.length).toList(), wanted)
        : _compareRelease(current, wanted);
    final ok = switch (op) {
      '>=' => compared >= 0,
      '<=' => compared <= 0,
      '>' => compared > 0,
      '<' => compared < 0,
      '==' => compared == 0,
      '!=' => compared != 0,
      _ => compared >= 0 &&
          (wanted.length < 2 ||
              _compareRelease(
                    current.take(wanted.length - 1).toList(),
                    wanted.take(wanted.length - 1).toList(),
                  ) ==
                  0),
    };
    if (!ok) return false;
  }
  return true;
}

/// 查 PyPI 官方 JSON 接口；查不到（404）返回 null，网络错误抛出。
Future<PypiLatest?> fetchPypiLatest(String name) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.getUrl(
      Uri.https('pypi.org', '/pypi/$name/json'),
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
        .timeout(const Duration(seconds: 30));
    final info = (jsonDecode(body) as Map<String, dynamic>)['info']
        as Map<String, dynamic>;
    return PypiLatest(
      version: info['version']?.toString() ?? '',
      requiresPython: info['requires_python']?.toString() ?? '',
    );
  } finally {
    client.close(force: true);
  }
}
