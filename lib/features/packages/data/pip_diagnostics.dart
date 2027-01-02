/// 复制日志前去掉网址里的账号密码和常见密钥参数。
String redactPipLog(String text) => text
    .replaceAllMapped(
      RegExp(r'(https?://)[^/\s@]+@'),
      (m) => '${m[1]}***@',
    )
    .replaceAllMapped(
      RegExp(
        r'([?&](?:token|key|apikey|api_key|password|auth)=)[^&\s]+',
        caseSensitive: false,
      ),
      (m) => '${m[1]}***',
    );

class PipFailure {
  const PipFailure(this.title, this.advice, {this.tryOfficial = false});

  final String title;
  final String advice;

  /// 换回官方源重试可能有用。
  final bool tryOfficial;
}

/// 从安装日志判断失败类型；顺序从最具体到最笼统。
PipFailure classifyPipFailure(List<String> log) {
  final text = log.join('\n').toLowerCase();
  bool has(String pattern) => RegExp(pattern).hasMatch(text);

  if (has(r'no space left|errno 28')) {
    return const PipFailure('存储空间不足', '清理手机空间后重试。');
  }
  if (has(r'pip 退出码 (137|9)\b|memoryerror|cannot allocate memory')) {
    return const PipFailure('内存不足', '关掉其他应用后重试。');
  }
  if (has(r'has inconsistent name')) {
    return const PipFailure('pip 版本过旧', '先在本页升级 pip 再装。');
  }
  if (has(r'403 client error|http error 403|403 forbidden')) {
    return const PipFailure(
      '源拒绝访问',
      '这个源可能屏蔽了你的网络，换一个源。',
      tryOfficial: true,
    );
  }
  if (has(r'temporary failure in name resolution|connectionerror|'
      r'failed to establish a new connection|read timed out|'
      r'readtimeouterror|connection reset|sslerror|certificate_verify_failed|'
      r'proxyerror')) {
    return const PipFailure('网络问题', '检查网络，或换一个源。', tryOfficial: true);
  }
  if (has(r'resolutionimpossible|conflicting dependencies')) {
    return const PipFailure('依赖版本冲突', '看日志里的冲突说明，放宽版本号后重试。');
  }
  if (has(r'failed building wheel|subprocess-exited-with-error|'
      r'metadata-generation-failed')) {
    return const PipFailure(
      '从源码编译失败',
      '这个版本可能没有预编译包，换一个版本试试；缺系统库时在终端用 apt 安装。',
      tryOfficial: true,
    );
  }
  if (has(r'requires a different python|requires-python')) {
    if (has(r'no matching distribution|could not find a version')) {
      return const PipFailure('Python 版本不符', '指定一个支持当前 Python 的旧版本。');
    }
  }
  if (has(r'no matching distribution|could not find a version')) {
    return const PipFailure(
      '源里找不到这个包或版本',
      '检查包名和版本号；镜像可能没同步。',
      tryOfficial: true,
    );
  }
  if (has(r'hashes do not match|hash mismatch')) {
    return const PipFailure('下载文件校验失败', '换一个源重试。', tryOfficial: true);
  }
  return const PipFailure('安装失败', '复制日志查看具体报错。');
}
