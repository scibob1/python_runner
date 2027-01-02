import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../application/terminal_mode_prefs.dart';
import '../application/terminal/debian_package_install.dart';
import '../application/terminal/debian_shell_session.dart';
import '../application/terminal/pty_shell_session.dart';
import '../application/terminal/session_manager.dart';
import '../application/terminal/terminal_session.dart';
import 'install_packages_dialog.dart';
import 'pages/terminal_hub_page.dart';
import 'shim_build_section.dart';
import 'ssh_text.dart';

/// The file whose presence turns on the script retry after proot exit 182.
/// ProotLoaderFailure.kt looks for the same name in the app's files directory.
const String autoRetryMarker = 'auto_retry_182';

Future<File> _markerFile() async =>
    File('${(await getApplicationSupportDirectory()).path}/$autoRetryMarker');

/// Workarounds that are not needed in normal use.
class ExperimentalPage extends StatefulWidget {
  const ExperimentalPage({super.key});

  @override
  State<ExperimentalPage> createState() => _ExperimentalPageState();
}

class _ExperimentalPageState extends State<ExperimentalPage> {
  final TerminalSessionManager _manager = TerminalSessionManager.instance;
  bool? _autoRetry;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final on = await (await _markerFile()).exists();
    if (mounted) setState(() => _autoRetry = on);
  }

  Future<void> _setAutoRetry(bool on) async {
    final file = await _markerFile();
    if (on) {
      await file.writeAsString('1');
    } else if (await file.exists()) {
      await file.delete();
    }
    if (mounted) setState(() => _autoRetry = on);
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  bool _isDebian(TerminalSession session) =>
      session is DebianShellSession ||
      (session is PtyShellSession && session.kind == 'debian-pty');

  /// A Debian terminal that accepts input: an open one, else a new one.
  Future<TerminalSession> _debianSession() async {
    for (final session in _manager.sessions.reversed) {
      if (_isDebian(session) && session.isAlive) return session;
    }
    final mode = await TerminalModePrefs.load();
    return mode == TerminalMode.pty
        ? _manager.createPtyDebian()
        : _manager.createDebian();
  }

  /// Input typed while the shell is still starting would be lost.
  Future<bool> _waitUntilRunning(TerminalSession session) async {
    for (var i = 0; i < 200; i++) {
      if (session.status == TerminalSessionStatus.running) return true;
      if (session.status == TerminalSessionStatus.failed) return false;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return false;
  }

  Future<void> _runInDebian(String command) async {
    final t = SshText.of(context);
    setState(() => _busy = true);
    try {
      final session = await _debianSession();
      if (!mounted) return;
      // The terminal page starts a new session, so it has to be open first.
      final closed = openTerminalHub(context, sessionId: session.id);
      if (await _waitUntilRunning(session)) {
        session.sendText(command);
      } else if (mounted) {
        _toast(t('Debian 终端没有启动成功', 'The Debian terminal did not start'));
      }
      await closed;
    } on StateError catch (e) {
      if (mounted) _toast(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install() async {
    final names = await showInstallPackagesDialog(context);
    if (names == null || names.isEmpty || !mounted) return;
    await _runInDebian(installPackagesCommand(names));
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(t('实验功能', 'Experimental'))),
      body: ListView(
        children: [
          if (_busy) const LinearProgressIndicator(),
          SwitchListTile(
            title: Text(t('脚本自动重试', 'Retry scripts automatically')),
            subtitle: Text(
              t(
                'Debian 脚本一启动就以退出码 182 失败时，自动再试 2 次。默认关闭。',
                'When a Debian script fails right at the start with exit 182, run it up to 2 more times. Off by default.',
              ),
            ),
            value: _autoRetry ?? false,
            onChanged: _autoRetry == null
                ? null
                : (value) => unawaited(_setAutoRetry(value)),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: Text(t('安装 Debian 软件包…', 'Install Debian packages…')),
            subtitle: Text(
              t(
                '在 Debian 终端里安装，失败自动重试',
                'Runs in the Debian terminal and retries on failure',
              ),
            ),
            enabled: !_busy,
            onTap: () => unawaited(_install()),
          ),
          ListTile(
            leading: const Icon(Icons.build_outlined),
            title: Text(t('修复安装状态', 'Repair install state')),
            subtitle: Text(
              t(
                '补完中断的 dpkg，修复依赖',
                'Finishes an interrupted dpkg and fixes dependencies',
              ),
            ),
            enabled: !_busy,
            onTap: () => unawaited(_runInDebian(repairInstallCommand())),
          ),
          const Divider(),
          const ShimBuildSection(),
        ],
      ),
    );
  }
}
