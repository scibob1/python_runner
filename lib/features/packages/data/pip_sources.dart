import 'dart:convert';
import 'dart:io';

/// 装包源。写进的偏好键和设置页的“PyPI 源”相同。
class PipSource {
  const PipSource(this.name, this.url);

  final String name;
  final String url;
}

const pipIndexPrefKey = 'pypi_index_url';
const officialIndexUrl = 'https://pypi.org/simple';
const torchCpuIndexUrl = 'https://download.pytorch.org/whl/cpu';

const pipSources = [
  PipSource('官方', officialIndexUrl),
  PipSource('清华', 'https://pypi.tuna.tsinghua.edu.cn/simple'),
  PipSource('阿里云', 'https://mirrors.aliyun.com/pypi/simple'),
  PipSource('豆瓣', 'https://pypi.doubanio.com/simple'),
  PipSource('中科大', 'https://pypi.mirrors.ustc.edu.cn/simple'),
  PipSource('华为云', 'https://repo.huaweicloud.com/repository/pypi/simple'),
  PipSource('腾讯云', 'https://mirrors.cloud.tencent.com/pypi/simple'),
  PipSource('torch CPU（仅装 torch 用）', torchCpuIndexUrl),
];

const quickPackages = [
  ('numpy', '数组计算'),
  ('pandas', '数据表'),
  ('matplotlib', '画图'),
  ('scipy', '科学计算'),
  ('scikit-learn', '机器学习'),
  ('opencv-python-headless', '图像处理'),
  ('requests', 'HTTP 请求'),
  ('httpx', '现代 HTTP 客户端'),
  ('beautifulsoup4', 'HTML 解析'),
  ('django', 'Web 框架'),
  ('sympy', '符号计算'),
  ('openpyxl', '读写 Excel'),
  ('rich', '终端美化'),
  ('pytest', '单元测试'),
  ('pygame', '游戏开发'),
  ('torch', '深度学习（CPU 版）'),
];

/// 名称（可带版本号）是否是默认源只给 CUDA 版的 torch 系列。
bool isTorchFamily(String spec) => RegExp(
      r'^\s*(torch|torchvision|torchaudio)\s*($|[=<>!~\[;])',
      caseSensitive: false,
    ).hasMatch(spec);

/// 批量安装的文本框内容整理成 requirements.txt。
String batchToRequirements(String text) {
  final plainNames = RegExp(r'^[A-Za-z0-9_.\-\[\]]+([\s,]+[A-Za-z0-9_.\-\[\]]+)+$');
  final lines = <String>[];
  for (final raw in text.split('\n')) {
    var line = raw.trim();
    if (line.startsWith('#')) continue;
    line = line.split(' #').first.trim();
    if (line.isEmpty) continue;
    if (plainNames.hasMatch(line)) {
      lines.addAll(line.split(RegExp(r'[\s,]+')));
    } else {
      lines.add(line);
    }
  }
  return lines.join('\n');
}

/// 索引页里最后一个 wheel 的下载地址；屏蔽页之类没有链接时返回 null。
Uri? lastWheelLink(String html, Uri page) {
  final links = RegExp(r'href="([^"]+?\.whl)(?:#[^"]*)?"').allMatches(html);
  if (links.isEmpty) return null;
  return page.resolve(links.last.group(1)!.replaceAll('&amp;', '&'));
}

Future<(Uri, List<int>)> _get(HttpClient client, Uri url) async {
  final request = await client.getUrl(url);
  final response = await request.close().timeout(const Duration(seconds: 10));
  if (response.statusCode != 200) {
    throw HttpException('HTTP ${response.statusCode}');
  }
  final bytes = await response
      .expand((chunk) => chunk)
      .toList()
      .timeout(const Duration(seconds: 20));
  var last = url;
  for (final redirect in response.redirects) {
    last = last.resolveUri(redirect.location);
  }
  return (last, bytes);
}

/// 像 pip 一样走一遍：取 six 的索引页，再下载一个 wheel。只通索引不算可用。
/// 返回总耗时毫秒；失败抛出，[HttpException.message] 说明原因。
Future<int> probeSource(String indexUrl) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    // 部分镜像按 User-Agent 拒绝非 pip 的请求。
    ..userAgent = 'pip/25.0';
  final watch = Stopwatch()..start();
  try {
    final base = indexUrl.endsWith('/') ? indexUrl : '$indexUrl/';
    final (page, html) = await _get(client, Uri.parse('${base}six/'));
    final wheel = lastWheelLink(utf8.decode(html, allowMalformed: true), page);
    if (wheel == null) throw const HttpException('索引页没有下载链接');
    final (_, file) = await _get(client, wheel);
    // wheel 是 zip，开头两个字节是 PK。
    if (file.length < 2 || file[0] != 0x50 || file[1] != 0x4b) {
      throw const HttpException('下载到的不是安装包');
    }
    return watch.elapsedMilliseconds;
  } finally {
    client.close(force: true);
  }
}
