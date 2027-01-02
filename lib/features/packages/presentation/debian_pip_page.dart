import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../../../services/runtime_keep_awake.dart';
import '../../../ui/app_materials.dart';
import '../application/package_controller.dart';
import '../data/free_space.dart';
import 'pip_install_tab.dart';
import 'pip_library_tab.dart';
import 'pip_schemes_tab.dart';
import 'pip_search_tab.dart';

/// 包管理页：库 / 搜索 / 安装 / 组合。两个运行引擎共用，只有 Debian 支持的操作按引擎隐藏。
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

  /// 应用目录所在分区的可用字节数；读不到时为 null。
  int? _free;

  /// torch、tensorflow 这类包解压后很大，低于这个值先提醒。
  static const _lowSpace = 3 * 1024 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _log = ref.read(packageControllerProvider).installLog;
    _readSpace();
    Future.microtask(() {
      ref.read(packageControllerProvider.notifier).ensureLoaded();
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _readSpace() async {
    final free = await readFreeSpace();
    if (mounted) setState(() => _free = free);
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
    ref.listen(packageControllerProvider.select((s) => s.isInstalling), (
      _,
      next,
    ) {
      RuntimeKeepAwake.installing.value = next;
      if (!next) _readSpace();
    });
    final busy = ref.watch(
      packageControllerProvider.select((s) => s.isInstalling),
    );

    final free = _free;
    final debian = ref.watch(
      packageControllerProvider.select((s) => s.supportsRequirementsInstall),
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
      // 底部导航栏盖在页面上，把它占的高度让出来。
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (free != null && free < _lowSpace)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: Text(
                  '可用空间只剩 ${formatBytes(free)}，装大包可能失败。',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (!debian)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: Text(
                  '内置引擎只能装纯 Python 包和 Chaquopy 提供的原生包。',
                  style: TextStyle(fontSize: 12),
                ),
              ),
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
      ),
    );
  }
}
