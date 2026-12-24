import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:python_runner/pages/app_file_picker_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../application/local_shell_prefs.dart';
import '../application/python_launch.dart';
import 'python_launcher.dart';
import 'ssh_text.dart';

const String _lastFileKey = 'py_run_last_file';
const String _lastArgsKey = 'py_run_last_args';

class _RunFileRequest {
  const _RunFileRequest(this.path, this.args);

  final String path;
  final String args;
}

/// Asks for a .py file and its arguments, then runs it in the embedded Python
/// with a new run console.
Future<void> showRunPythonFileDialog(BuildContext context, WidgetRef ref) async {
  final t = SshText.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final prefs = await SharedPreferences.getInstance();
  if (!context.mounted) return;
  final request = await showDialog<_RunFileRequest>(
    context: context,
    builder: (_) => _RunFileDialog(
      initialPath: prefs.getString(_lastFileKey) ?? '',
      initialArgs: prefs.getString(_lastArgsKey) ?? '',
    ),
  );
  if (request == null) return;
  await prefs.setString(_lastFileKey, request.path);
  await prefs.setString(_lastArgsKey, request.args);
  try {
    final file = File(request.path);
    if (!file.existsSync()) {
      messenger.showSnackBar(
        SnackBar(content: Text(t('找不到文件：${request.path}', 'File not found: ${request.path}'))),
      );
      return;
    }
    final source = utf8.decode(await file.readAsBytes(), allowMalformed: true);
    final args =
        request.args.trim().isEmpty ? <String>[] : shellSplit(request.args);
    if (!context.mounted) return;
    await launchPython(
      context,
      ref,
      PythonLaunch(
        mode: PythonLaunchMode.file,
        displayName: file.uri.pathSegments.last,
        filePath: file.path,
        source: source,
        args: args,
        cwd: file.parent.path,
      ),
    );
  } on PythonCommandException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
  } catch (error) {
    messenger.showSnackBar(SnackBar(content: Text('$error')));
  }
}

class _RunFileDialog extends StatefulWidget {
  const _RunFileDialog({required this.initialPath, required this.initialArgs});

  final String initialPath;
  final String initialArgs;

  @override
  State<_RunFileDialog> createState() => _RunFileDialogState();
}

class _RunFileDialogState extends State<_RunFileDialog> {
  late final TextEditingController _path =
      TextEditingController(text: widget.initialPath);
  late final TextEditingController _args =
      TextEditingController(text: widget.initialArgs);

  @override
  void dispose() {
    _path.dispose();
    _args.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final t = SshText.of(context);
    final result = await AppFilePickerPage.pickFile(
      context,
      title: t('选择 Python 文件', 'Choose a Python file'),
      allowedExtensions: const ['py'],
      allowSystemPicker: false,
    );
    if (result == null || result.path.isEmpty || !mounted) return;
    setState(() => _path.text = result.path);
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return AlertDialog(
      title: Text(t('运行 Python 文件', 'Run a Python file')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _path,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: t('文件路径', 'File path'),
                hintText: '/sdcard/Download/demo.py',
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.folder_open, size: 18),
                label: Text(t('选择文件…', 'Choose a file…')),
              ),
            ),
            TextField(
              controller: _args,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: t('参数（可选）', 'Arguments (optional)'),
                helperText: t(
                  '相当于 sys.argv[1:]，空格分隔，可用引号',
                  'Becomes sys.argv[1:], space separated, quotes allowed',
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: () {
            final path = _path.text.trim();
            if (path.isEmpty) return;
            Navigator.pop(context, _RunFileRequest(path, _args.text));
          },
          child: Text(t('运行', 'Run')),
        ),
      ],
    );
  }
}

class _ShellDirChoice {
  const _ShellDirChoice(this.local, this.debian);

  /// Empty means the default.
  final String local;
  final String debian;
}

/// Lets the user pick where the local shell and Debian terminals start.
/// [forDebian] opens it on the Debian setting. Returns true when the setting
/// it was opened on changed.
Future<bool> showLocalShellSettingsDialog(
  BuildContext context, {
  bool forDebian = false,
}) async {
  final support = (await getApplicationSupportDirectory()).path;
  final local = await LocalShellPrefs.loadStartDir() ?? '';
  final debian = await LocalShellPrefs.loadDebianStartDir() ?? '';
  final scriptDir = await LocalShellPrefs.loadScriptWorkingDir();
  if (!context.mounted) return false;
  final choice = await showDialog<_ShellDirChoice>(
    context: context,
    builder: (_) => _ShellSettingsDialog(
      current: _ShellDirChoice(local, debian),
      supportDir: support,
      scriptDir: scriptDir,
      forDebian: forDebian,
    ),
  );
  if (choice == null) return false;
  await LocalShellPrefs.saveStartDir(choice.local);
  await LocalShellPrefs.saveDebianStartDir(choice.debian);
  return forDebian ? choice.debian != debian : choice.local != local;
}

class _ShellSettingsDialog extends StatefulWidget {
  const _ShellSettingsDialog({
    required this.current,
    required this.supportDir,
    required this.scriptDir,
    required this.forDebian,
  });

  final _ShellDirChoice current;
  final String supportDir;
  final String? scriptDir;
  final bool forDebian;

  @override
  State<_ShellSettingsDialog> createState() => _ShellSettingsDialogState();
}

class _ShellSettingsDialogState extends State<_ShellSettingsDialog> {
  late final TextEditingController _local =
      TextEditingController(text: widget.current.local);
  late final TextEditingController _debian =
      TextEditingController(text: widget.current.debian);
  late bool _forDebian = widget.forDebian;
  String? _error;

  TextEditingController get _dir => _forDebian ? _debian : _local;

  @override
  void dispose() {
    _local.dispose();
    _debian.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final t = SshText.of(context);
    final result = await AppFilePickerPage.pickFolder(
      context,
      title: t('选择终端的启动目录', 'Choose the terminal start directory'),
    );
    if (result == null || result.path.isEmpty || !mounted) return;
    _use(result.path);
  }

  void _use(String path) {
    setState(() {
      _dir.text = path;
      _error = null;
    });
  }

  /// A Debian path may also exist only inside the Debian file system.
  bool _exists(String path, {required bool debian}) =>
      path.isEmpty ||
      Directory(path).existsSync() ||
      (debian &&
          path.startsWith('/') &&
          Directory('${widget.supportDir}/linux_like/rootfs$path')
              .existsSync());

  void _save() {
    final t = SshText.of(context);
    final local = _local.text.trim();
    final debian = _debian.text.trim();
    final localOk = _exists(local, debian: false);
    if (!localOk || !_exists(debian, debian: true)) {
      setState(() {
        _forDebian = localOk;
        _error = t('目录不存在', 'Directory does not exist');
      });
      return;
    }
    Navigator.pop(context, _ShellDirChoice(local, debian));
  }

  Widget _preset(String label, String path) =>
      ActionChip(label: Text(label), onPressed: () => _use(path));

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    final scriptDir = widget.scriptDir;
    return AlertDialog(
      title: Text(t('终端启动目录', 'Terminal start directory')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final debian in const [false, true])
                  ChoiceChip(
                    label: Text(
                      debian
                          ? t('Debian 终端', 'Debian terminal')
                          : t('本机 Shell', 'Local shell'),
                    ),
                    selected: _forDebian == debian,
                    onSelected: (_) => setState(() {
                      _forDebian = debian;
                      _error = null;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _dir,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: t('目录', 'Directory'),
                hintText: _forDebian ? '/root' : widget.supportDir,
                errorText: _error,
                helperText: _forDebian
                    ? t('留空即 /root', 'Leave empty for /root')
                    : t(
                        '留空即使用默认（应用私有目录）',
                        'Leave empty for the default (the app private directory)',
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                _preset(t('默认', 'Default'), ''),
                if (scriptDir != null)
                  _preset(t('脚本工作目录', 'Script working dir'), scriptDir),
                _preset(t('手机存储', 'Phone storage'), '/sdcard'),
                _preset(t('下载', 'Downloads'), '/sdcard/Download'),
                _preset(t('文档', 'Documents'), '/sdcard/Documents'),
                _preset('PythonRunner', '/sdcard/Download/PythonRunner'),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.folder_open, size: 18),
                label: Text(t('选择文件夹…', 'Choose a folder…')),
              ),
            ),
            Text(
              t(
                '对之后新开的终端生效。访问手机存储需要授予文件访问权限。',
                'Applies to terminals opened afterwards. Phone storage needs the file access permission.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(onPressed: _save, child: Text(t('保存', 'Save'))),
      ],
    );
  }
}
