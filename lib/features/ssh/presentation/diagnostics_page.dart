import 'dart:async';

import 'package:flutter/material.dart';

import '../application/proot_debug_prefs.dart';
import 'debian_runtime_settings.dart';
import 'loader_probe_page.dart';
import 'ssh_text.dart';
import 'ui_cost_dialog.dart';

/// Tools for finding out why something fails; not needed in normal use.
class DiagnosticsPage extends StatefulWidget {
  const DiagnosticsPage({super.key});

  @override
  State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends State<DiagnosticsPage> {
  ProotDebugLevel? _debug;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final debug = await ProotDebugPrefs.load();
    if (mounted) setState(() => _debug = debug);
  }

  Future<void> _save(ProotDebugLevel level) async {
    await ProotDebugPrefs.save(level);
    if (mounted) setState(() => _debug = level);
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(t('诊断', 'Diagnostics'))),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.fact_check_outlined),
            title: Text(t('运行时诊断', 'Runtime diagnostics')),
            subtitle: Text(
              t(
                'Debian 的路径、兼容模式和自检结果，可以复制',
                'Paths, compatibility mode and self-check results of Debian; can be copied',
              ),
            ),
            onTap: () => unawaited(openDebianDiagnostics(context)),
          ),
          ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: Text(t('退出码 182 探测', 'Exit 182 probe')),
            onTap: () => unawaited(
              Navigator.push<void>(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => const LoaderProbePage(),
                ),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: Text(t('耗时统计', 'Time spent')),
            onTap: () => unawaited(showUiCostDialog(context)),
          ),
          const Divider(),
          ListTile(
            title: Text(t('proot 调试输出', 'proot debug output')),
            subtitle: Text(
              t(
                '打开后，新开的 Debian 终端里会打印大量调试信息，平时请保持“关”',
                'When on, new Debian terminals print a lot of debug output; keep it Off otherwise',
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: [
                for (final entry in <(ProotDebugLevel, String, String)>[
                  (ProotDebugLevel.off, '关', 'Off'),
                  (ProotDebugLevel.brief, '简要', 'Brief'),
                  (ProotDebugLevel.detailed, '详细', 'Detailed'),
                ])
                  ChoiceChip(
                    label: Text(t(entry.$2, entry.$3)),
                    selected: _debug == entry.$1,
                    onSelected: (_) => unawaited(_save(entry.$1)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
