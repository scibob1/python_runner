import 'package:flutter/material.dart';

import '../application/terminal/debian_package_install.dart';
import 'ssh_text.dart';

/// Asks for the packages to install in the Debian terminal. Returns the
/// validated names, or null when cancelled.
Future<List<String>?> showInstallPackagesDialog(BuildContext context) {
  return showDialog<List<String>>(
    context: context,
    builder: (_) => const _InstallPackagesDialog(),
  );
}

class _InstallPackagesDialog extends StatefulWidget {
  const _InstallPackagesDialog();

  @override
  State<_InstallPackagesDialog> createState() => _InstallPackagesDialogState();
}

class _InstallPackagesDialogState extends State<_InstallPackagesDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _invalid = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final names = parsePackageNames(_controller.text);
    if (names == null) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.pop(context, names);
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return AlertDialog(
      title: Text(t('安装软件包', 'Install packages')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: 'gcc  libffi-dev',
              errorText: _invalid
                  ? t(
                      '只能写小写字母、数字和 . + -，用空格分隔，最多 ${kMaxPackagesPerInstall} 个',
                      'Lowercase letters, digits and . + - only, separated by spaces, at most $kMaxPackagesPerInstall',
                    )
                  : null,
            ),
            onChanged: (_) {
              if (_invalid) setState(() => _invalid = false);
            },
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          Text(
            t(
              '会在当前 Debian 终端里执行：先修复未完成的 dpkg，再安装。失败会自动重试，最多 $kMaxInstallAttempts 次。终端里正在跑其它程序时请先等它结束。',
              'Runs in the current Debian terminal: finishes an interrupted dpkg first, then installs. Failures are retried automatically, at most $kMaxInstallAttempts times. Wait until the terminal is idle first.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(t('安装', 'Install')),
        ),
      ],
    );
  }
}
