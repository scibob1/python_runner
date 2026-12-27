import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'debian_runtime_settings.dart';
import 'diagnostics_page.dart';
import 'experimental_page.dart';
import 'python_run_dialogs.dart';
import 'ssh_text.dart';
import 'terminal_mode_dialog.dart';
import 'warm_runtime_dialog.dart';

/// Opens the one place for everything that can be set about the terminals.
Future<void> openTerminalOptions(BuildContext context) {
  return Navigator.push<void>(
    context,
    MaterialPageRoute<void>(builder: (_) => const TerminalOptionsPage()),
  );
}

class TerminalOptionsPage extends StatefulWidget {
  const TerminalOptionsPage({super.key});

  @override
  State<TerminalOptionsPage> createState() => _TerminalOptionsPageState();
}

class _TerminalOptionsPageState extends State<TerminalOptionsPage> {
  bool? _compat;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final compat = await loadDebianCompatMode();
    if (mounted) setState(() => _compat = compat);
  }

  Future<void> _setCompat(bool value) async {
    setState(() => _compat = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(debianCompatModeKey, value);
  }

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
  );

  Widget _entry(IconData icon, String title, VoidCallback onTap) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );

  void _open(Widget page) {
    unawaited(
      Navigator.push<void>(
        context,
        MaterialPageRoute<void>(builder: (_) => page),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(t('终端设置', 'Terminal settings'))),
      body: ListView(
        children: [
          _title(t('通用', 'General')),
          _entry(
            Icons.keyboard_outlined,
            t('终端模式与长命令显示', 'Terminal mode and long commands'),
            () => unawaited(showTerminalModeDialog(context)),
          ),
          _title(t('启动目录（新开的终端生效）', 'Start directory (new terminals)')),
          _entry(
            Icons.folder_open_outlined,
            t('本机 Shell', 'Local shell'),
            () => unawaited(showLocalShellSettingsDialog(context)),
          ),
          _entry(
            Icons.folder_open_outlined,
            'Debian',
            () => unawaited(
              showLocalShellSettingsDialog(context, forDebian: true),
            ),
          ),
          _title('Debian'),
          SwitchListTile(
            title: Text(t('兼容模式', 'Compatibility mode')),
            subtitle: Text(
              t(
                '鸿蒙上请保持打开，否则 getcwd 等调用会失败。改动对新开的终端和脚本生效',
                'Keep on under HarmonyOS, or getcwd and similar calls fail. Applies to terminals and scripts started afterwards',
              ),
            ),
            value: _compat ?? true,
            onChanged: _compat == null ? null : _setCompat,
          ),
          _entry(
            Icons.local_fire_department_outlined,
            t('预热运行环境', 'Warm runtime'),
            () => unawaited(showWarmRuntimeDialog(context)),
          ),
          const Divider(),
          _entry(
            Icons.science_outlined,
            t('实验功能', 'Experimental'),
            () => _open(const ExperimentalPage()),
          ),
          _entry(
            Icons.fact_check_outlined,
            t('诊断', 'Diagnostics'),
            () => _open(const DiagnosticsPage()),
          ),
        ],
      ),
    );
  }
}
