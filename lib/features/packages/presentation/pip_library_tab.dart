import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/package_info.dart';
import '../../../services/native_bridge.dart';
import '../../../ui/app_toolbars.dart';
import '../../../widgets/confirm_dialog.dart';
import '../../ssh/application/warm_prefs.dart';
import '../application/package_controller.dart';
import '../data/pip_index.dart';
import '../data/pip_sources.dart';
import '../data/pip_versions.dart';
import '../data/warm_modules.dart';

/// “库”页：应用目录里的包可更新、卸载；系统和终端装的包只读。
class PipLibraryTab extends ConsumerStatefulWidget {
  const PipLibraryTab({super.key});

  @override
  ConsumerState<PipLibraryTab> createState() => _PipLibraryTabState();
}

class _PipLibraryTabState extends ConsumerState<PipLibraryTab>
    with AutomaticKeepAliveClientMixin {
  static const _pageSize = 50;

  final _search = TextEditingController();
  String _query = '';
  int _shown = _pageSize;
  bool _showOthers = false;
  bool _checking = false;
  String _checkStatus = '';

  /// 包名 -> PyPI 最新版。
  Map<String, PypiLatest> _latest = const {};
  String _python = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<String> _guestPython() async {
    try {
      final info = await NativeBridge().getLinuxLikeRuntimeInfo();
      final rootfs = info['rootfsDir'] ?? '';
      final pattern = RegExp(r'/python(3\.\d+)$');
      await for (final entry in Directory('$rootfs/usr/bin').list()) {
        final match = pattern.firstMatch(entry.path);
        if (match != null) return match.group(1)!;
      }
    } catch (_) {
      // 读不到版本时不按 Python 版本过滤。
    }
    return '';
  }

  bool _checkable(PackageInfo pkg) =>
      pkg.isUserPackage &&
      (pkg.location.isEmpty || pkg.location == '应用目录') &&
      !isFromOtherIndex(pkg.version);

  Future<void> _checkUpdates(List<PackageInfo> packages) async {
    final targets = packages.where(_checkable).toList();
    setState(() {
      _checking = true;
      _checkStatus = '检测中 0/${targets.length}';
    });
    final python = await _guestPython();
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(pipIndexPrefKey)?.trim() ?? '';
    final source = saved.isEmpty ? officialIndexUrl : saved;
    final found = <String, PypiLatest>{};
    var done = 0;
    var failed = 0;
    for (var start = 0; start < targets.length; start += 4) {
      await Future.wait(
        targets.skip(start).take(4).map((pkg) async {
          try {
            final latest = await fetchLatest(source, pkg.name, python);
            if (latest != null) found[pkg.name] = latest;
          } catch (_) {
            failed++;
          }
          done++;
        }),
      );
      if (!mounted) return;
      setState(() => _checkStatus = '检测中 $done/${targets.length}');
    }
    if (!mounted) return;
    final updates = targets.where((pkg) {
      final latest = found[pkg.name];
      return latest != null && isNewerVersion(latest.version, pkg.version);
    }).length;
    setState(() {
      _checking = false;
      _latest = found;
      _python = python;
      _checkStatus = '检测了 ${targets.length} 个应用目录的包，$updates 个有新版'
          '${failed > 0 ? '，$failed 个查询失败' : ''}';
    });
  }

  Future<void> _update(PackageInfo pkg, String version) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: '更新 ${pkg.name}',
      content: '${pkg.version} → $version\n依赖会一起重新下载。',
      confirmText: '更新',
      confirmColor: Theme.of(context).colorScheme.primary,
    );
    if (!confirmed || !mounted) return;
    final controller = ref.read(packageControllerProvider.notifier);
    final prefs = await SharedPreferences.getInstance();
    await controller.repair(
      pkg.name,
      version: version,
      indexUrl: prefs.getString('pypi_index_url'),
    );
  }

  Future<void> _repair(PackageInfo pkg) async {
    final controller = ref.read(packageControllerProvider.notifier);
    final prefs = await SharedPreferences.getInstance();
    await controller.repair(
      pkg.name,
      version: pkg.version,
      indexUrl: prefs.getString('pypi_index_url'),
    );
  }

  Future<void> _uninstall(PackageInfo pkg) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: '卸载 ${pkg.name}',
      content: '同时清理不再被需要的依赖。',
      confirmText: '卸载',
      confirmColor: Theme.of(context).colorScheme.error,
    );
    if (!confirmed || !mounted) return;
    final result = await ref
        .read(packageControllerProvider.notifier)
        .uninstall(pkg.name);
    if (!result.success) {
      _snack(result.message.isEmpty ? '卸载失败' : result.message);
    } else if (result.removedDependencies.isEmpty) {
      _snack('已卸载 ${pkg.name}');
    } else {
      _snack('已卸载 ${pkg.name}，并清理 ${result.removedDependencies.join('、')}');
    }
  }

  /// 点一个包：复制名称，或加入、移出预热。
  Future<void> _actions(PackageInfo pkg) async {
    // 预热只有 Debian 有。
    if (!ref.read(packageControllerProvider).supportsRequirementsInstall) {
      _copy(pkg.name, '已复制 ${pkg.name}');
      return;
    }
    var supportDir = '';
    var modules = const <String>[];
    WarmSettings? warm;
    try {
      supportDir = (await getApplicationSupportDirectory()).path;
      modules = await installedModules(pkg.name, debianPackageDirs(supportDir));
      warm = await loadWarmSettings(supportDir);
    } catch (_) {
      // 读不到时只提供复制。
    }
    if (!mounted) return;
    final settings = warm;
    final preload =
        settings == null ? const <String>[] : parsePreload(settings.preload);
    final included = preloadContains(preload, modules);
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(pkg.name),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, 'copy'),
            child: const Text('复制包名'),
          ),
          if (settings != null && modules.isNotEmpty)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, 'warm'),
              child: Text(
                included
                    ? '移出预热'
                    : '加入预热（导入 ${modules.join('、')}）'
                        '${settings.enabled ? '' : '，并开启预热'}',
              ),
            ),
        ],
      ),
    );
    if (choice == 'copy') {
      _copy(pkg.name, '已复制 ${pkg.name}');
    } else if (choice == 'warm' && settings != null) {
      await saveWarmSettings(
        supportDir,
        WarmSettings(
          enabled: settings.enabled || !included,
          preload: (included
                  ? removeFromPreload(preload, modules)
                  : addToPreload(preload, modules))
              .join(','),
        ),
      );
      _snack(
        included ? '已移出预热' : '已加入预热，下次开 Debian 终端或运行脚本时生效',
      );
    }
  }

  void _copy(String text, String message) {
    Clipboard.setData(ClipboardData(text: text));
    _snack(message);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final packages = ref.watch(
      packageControllerProvider.select((s) => s.packages),
    );
    final loading = ref.watch(
      packageControllerProvider.select(
        (s) => s.isInitialLoading || s.isRefreshing,
      ),
    );
    final loadError = ref.watch(
      packageControllerProvider.select((s) => s.loadError),
    );
    final busy = ref.watch(
      packageControllerProvider.select((s) => s.isInstalling),
    );

    final debian = ref.watch(
      packageControllerProvider.select((s) => s.supportsRequirementsInstall),
    );

    bool matches(PackageInfo p) =>
        _query.isEmpty || p.name.toLowerCase().contains(_query);
    final mine = packages.where((p) => p.isUserPackage).toList();
    final mineShown = mine.where(matches).toList();
    final others = packages
        .where((p) => !p.isUserPackage && matches(p))
        .toList();

    final rows = <Widget Function()>[
      () => _header('${debian ? '应用目录' : '已安装'}（${mineShown.length}）'),
      for (final pkg in mineShown.take(_shown))
        () => _tile(pkg, busy, debian),
      if (mineShown.length > _shown)
        () => TextButton(
              onPressed: () => setState(() => _shown += _pageSize),
              child: Text('显示更多（还有 ${mineShown.length - _shown} 个）'),
            ),
      () => ListTile(
            dense: true,
            title: Text(
              '${debian ? '系统和终端的包' : '内置包'}（${others.length}，只读）',
            ),
            trailing: Icon(
              _showOthers ? Icons.expand_less : Icons.expand_more,
            ),
            onTap: () => setState(() => _showOthers = !_showOthers),
          ),
      if (_showOthers)
        for (final pkg in others) () => _tile(pkg, busy, debian),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: AppSearchBar(
            controller: _search,
            hintText: '搜索已安装的包',
            onChanged: (value) => setState(() {
              _query = value.trim().toLowerCase();
              _shown = _pageSize;
            }),
            onClear: () => setState(() {
              _search.clear();
              _query = '';
            }),
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('刷新'),
              onPressed: loading || busy
                  ? null
                  : () =>
                      ref.read(packageControllerProvider.notifier).refresh(),
            ),
            // 内置引擎没有覆盖升级，检测了也更新不了。
            if (debian)
              TextButton.icon(
              icon: const Icon(Icons.system_update_alt, size: 18),
              label: const Text('检测更新'),
              onPressed: _checking || busy || mine.isEmpty
                  ? null
                  : () => _checkUpdates(mine),
            ),
            TextButton.icon(
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('复制清单'),
              onPressed: mine.isEmpty
                  ? null
                  : () => _copy(
                        mine.map((p) => '${p.name}==${p.version}').join('\n'),
                        '已复制 ${mine.length} 个包',
                      ),
            ),
          ],
        ),
        if (_checkStatus.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(_checkStatus, style: const TextStyle(fontSize: 12)),
          ),
        if (loading) const LinearProgressIndicator(minHeight: 2),
        if (loadError != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '读取包列表失败：$loadError',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) => rows[index](),
          ),
        ),
      ],
    );
  }

  Widget _header(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
      );

  Widget _tile(PackageInfo pkg, bool busy, bool debian) {
    final latest = _latest[pkg.name];
    final update = latest != null &&
            _checkable(pkg) &&
            isNewerVersion(latest.version, pkg.version)
        ? latest
        : null;
    final target =
        update != null && acceptsPython(update.requiresPython, _python)
            ? update.version
            : null;
    final subtitle = [
      pkg.version,
      if (pkg.location.isNotEmpty) pkg.location,
      if (target != null) '可更新 $target',
      if (update != null && target == null) '新版 ${update.version} 需要更高的 Python',
      if (pkg.hasBrokenIntegrity) '损坏 ${pkg.integrityMessage}',
    ].join(' · ');

    return ListTile(
      dense: true,
      title: Text(pkg.name),
      subtitle: Text(
        subtitle,
        style: pkg.hasBrokenIntegrity
            ? TextStyle(color: Theme.of(context).colorScheme.error)
            : null,
      ),
      onTap: () => _actions(pkg),
      onLongPress: () => _copy(pkg.name, '已复制 ${pkg.name}'),
      trailing: !pkg.isUserPackage
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (debian && pkg.hasBrokenIntegrity)
                  IconButton(
                    tooltip: '修复',
                    icon: const Icon(Icons.build_outlined, size: 20),
                    onPressed: busy ? null : () => _repair(pkg),
                  ),
                if (debian && target != null)
                  IconButton(
                    tooltip: '更新',
                    icon: const Icon(Icons.upgrade, size: 20),
                    onPressed: busy ? null : () => _update(pkg, target),
                  ),
                IconButton(
                  tooltip: '卸载',
                  icon: Icon(
                    Icons.delete_outline,
                    size: 20,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: busy ? null : () => _uninstall(pkg),
                ),
              ],
            ),
    );
  }
}
