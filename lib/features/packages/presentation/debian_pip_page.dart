import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../../../ui/app_materials.dart';
import '../application/package_controller.dart';
import 'pip_install_tab.dart';
import 'pip_library_tab.dart';
import 'pip_schemes_tab.dart';
import 'pip_search_tab.dart';

/// Debian 引擎的包管理页：库 / 搜索 / 安装 / 组合。
class DebianPipPage extends ConsumerStatefulWidget {
  const DebianPipPage({super.key});

  @override
  ConsumerState<DebianPipPage> createState() => _DebianPipPageState();
}

class _DebianPipPageState extends ConsumerState<DebianPipPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this);

  /// 控制器会在成功后清空日志，这里留一份给“安装”页继续显示。
  List<String> _log = const [];

  @override
  void initState() {
    super.initState();
    _log = ref.read(packageControllerProvider).installLog;
    Future.microtask(() {
      ref.read(packageControllerProvider.notifier).ensureLoaded();
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _clearLog() {
    setState(() => _log = const []);
    ref.read(packageControllerProvider.notifier).clearInstallLog();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(packageControllerProvider.select((s) => s.installLog), (_, next) {
      if (next.isNotEmpty) setState(() => _log = next);
    });
    final busy = ref.watch(
      packageControllerProvider.select((s) => s.isInstalling),
    );

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: appGlassBarBackground(context),
        title: Text(
          AppLocalizations.of(context)!.packageManager,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: '库'),
            Tab(text: '搜索'),
            Tab(text: '安装'),
            Tab(text: '组合'),
          ],
        ),
      ),
      body: Column(
        children: [
          if (busy) const LinearProgressIndicator(minHeight: 2),
          if (busy && _log.isNotEmpty)
            InkWell(
              onTap: () => _tabs.animateTo(2),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                child: Text(
                  _log.last,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                const PipLibraryTab(),
                PipSearchTab(onInstalling: () => _tabs.animateTo(2)),
                PipInstallTab(log: _log, onClearLog: _clearLog),
                PipSchemesTab(onInstalling: () => _tabs.animateTo(2)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
