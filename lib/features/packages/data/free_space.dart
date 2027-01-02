import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// `df -k` 输出里的可用字节数；看不懂时返回 null。
int? parseDfAvailable(String output) {
  final fields = output.trim().split(RegExp(r'\s+'));
  // 百分比那一列前面就是可用块数；长设备名换行也不影响。
  final percent = fields.lastIndexWhere(RegExp(r'^\d+%$').hasMatch);
  if (percent < 1) return null;
  final blocks = int.tryParse(fields[percent - 1]);
  return blocks == null ? null : blocks * 1024;
}

String formatBytes(int bytes) {
  const gb = 1024 * 1024 * 1024;
  return bytes >= gb
      ? '${(bytes / gb).toStringAsFixed(1)} GB'
      : '${bytes ~/ (1024 * 1024)} MB';
}

/// 应用目录所在分区的可用空间；读不到返回 null。
Future<int?> readFreeSpace() async {
  if (!Platform.isAndroid) return null;
  try {
    final dir = await getApplicationSupportDirectory();
    final result = await Process.run('/system/bin/df', ['-k', dir.path]);
    return result.exitCode == 0
        ? parseDfAvailable(result.stdout.toString())
        : null;
  } catch (_) {
    return null;
  }
}
