import 'dart:convert';

import 'pip_catalog.dart';

/// 一组一起安装的包。
class PipScheme {
  const PipScheme(this.name, this.packages);

  final String name;
  final List<String> packages;
}

const pipSchemesPrefKey = 'pip_schemes';

const presetSchemes = [
  PipScheme('Web 开发', ['flask', 'beautifulsoup4', 'httpx']),
  PipScheme('爬虫', ['beautifulsoup4', 'httpx', 'fake-useragent']),
  PipScheme('数据处理', ['numpy', 'pandas', 'matplotlib', 'openpyxl', 'sympy']),
  PipScheme('文档办公', ['openpyxl', 'python-docx', 'pypdf']),
  PipScheme('测试开发', ['pytest', 'rich']),
];

/// 想做某件事该装什么。
const pipGuides = [
  ('画图', 'matplotlib。终端没有图形窗口，用 savefig 存成图片。'),
  ('机器学习', 'scikit-learn；深度学习用 torch（CPU 版）。'),
  ('图像处理和识别', 'opencv-python-headless；验证码识别用 ddddocr。'),
  ('网页抓取', 'httpx、beautifulsoup4。'),
  ('音视频转换', '在终端执行 apt install ffmpeg。'),
  ('图形界面', 'tkinter、kivy、pygame 需要图形显示，这里没有。'),
];

String encodeSchemes(List<PipScheme> schemes) => jsonEncode([
      for (final scheme in schemes)
        {'name': scheme.name, 'pkgs': scheme.packages},
    ]);

/// 读不懂的内容按空列表处理。
List<PipScheme> decodeSchemes(String? raw) {
  if (raw == null || raw.isEmpty) return [];
  try {
    return [
      for (final item in jsonDecode(raw) as List)
        PipScheme(
          (item as Map)['name'].toString(),
          [for (final pkg in item['pkgs'] as List) pkg.toString()],
        ),
    ];
  } catch (_) {
    return [];
  }
}

class CatalogEntry {
  const CatalogEntry({
    required this.name,
    required this.description,
    required this.category,
    required this.sourceOnly,
  });

  final String name;
  final String description;
  final String category;
  final bool sourceOnly;
}

final catalogEntries = <CatalogEntry>[
  for (final category in pipCatalog.entries)
    for (final item in category.value.split(';'))
      CatalogEntry(
        name: item.split('|').first,
        description: item.split('|')[1],
        category: category.key,
        sourceOnly: item.endsWith('|源码包'),
      ),
];
