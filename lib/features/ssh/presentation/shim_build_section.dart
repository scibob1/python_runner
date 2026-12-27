import 'dart:async';

import 'package:flutter/material.dart';

import '../application/terminal/guest_exec_shim.dart';
import '../application/terminal/guest_exec_shim_build.dart';
import 'ssh_text.dart';

/// The small library that lets "#!" scripts start inside Debian, built on the
/// phone with one tap.
class ShimBuildSection extends StatefulWidget {
  const ShimBuildSection({super.key});

  @override
  State<ShimBuildSection> createState() => _ShimBuildSectionState();
}

class _ShimBuildSectionState extends State<ShimBuildSection> {
  bool _installed = false;
  ShimBuildProgress? _build;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    await GuestExecShim.ensureSource();
    final installed = await GuestExecShim.isInstalled();
    if (mounted) setState(() => _installed = installed);
  }

  Future<void> _buildShim() async {
    await GuestExecShim.ensureSource();
    await GuestExecShimBuilder().build((progress) {
      if (mounted) setState(() => _build = progress);
    });
    final installed = await GuestExecShim.isInstalled();
    if (mounted) setState(() => _installed = installed);
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    final note = Theme.of(context).textTheme.bodySmall;
    final progress = _build;
    final building = progress?.status == ShimBuildStatus.building;
    final attempt = progress?.attempt ?? 0;
    final message = switch (progress?.status) {
      null => '',
      ShimBuildStatus.building =>
        attempt == 0
            ? t('正在启动 Debian …', 'Starting Debian …')
            : t(
                '正在编译（第 $attempt/$kShimBuildAttempts 次尝试）…',
                'Compiling (attempt $attempt/$kShimBuildAttempts) …',
              ),
      ShimBuildStatus.done => t(
        '编译完成，新开的 Debian 终端会启用。',
        'Built; new Debian terminals use it.',
      ),
      ShimBuildStatus.noGcc => t(
        'Debian 里没有 gcc。用本页的“安装 Debian 软件包”安装 gcc libc6-dev，然后再点编译。',
        'Debian has no gcc. Install gcc libc6-dev with \"Install Debian packages\" on this page, then build again.',
      ),
      ShimBuildStatus.failed => t('编译失败。', 'The build failed.'),
      ShimBuildStatus.busy => t(
        '上一次编译还没结束，请稍后再进这个页面。',
        'A build is still running; open this page again later.',
      ),
    };
    final detail = progress?.detail ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('Debian 脚本兼容层', 'Debian script compatibility'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            t(
              '这台手机上，在 Debian 里直接运行以 #! 开头的脚本会报“bad interpreter: Bad address”，apt 的签名检查、dpkg 的安装脚本、./configure 都会因此失败。装上这个小库后，脚本改由解释器直接启动。',
              'On this phone, running a script that starts with #! directly inside Debian fails with \"bad interpreter: Bad address\", which breaks apt signature checks, dpkg install scripts and ./configure. With this small library, scripts are started through their interpreter instead.',
            ),
            style: note,
          ),
          const SizedBox(height: 4),
          Text(
            _installed
                ? t(
                    '状态：已安装，新开的 Debian 终端会自动启用。关闭它：rm ${GuestExecShim.guestLibraryPath}',
                    'Status: installed; new Debian terminals use it. To turn it off: rm ${GuestExecShim.guestLibraryPath}',
                  )
                : t(
                    '状态：未安装。点下面的按钮编译一次（Debian 里要有 gcc）。',
                    'Status: not installed. Build it once with the button below (Debian needs gcc).',
                  ),
            style: note,
          ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.build, size: 16),
            label: Text(
              _installed ? t('重新编译', 'Rebuild') : t('一键编译', 'Build now'),
            ),
            onPressed: building ? null : () => unawaited(_buildShim()),
          ),
          if (building) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
          if (message.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(message, style: note),
          ],
          if (detail.isNotEmpty)
            SelectableText(
              detail,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
        ],
      ),
    );
  }
}
