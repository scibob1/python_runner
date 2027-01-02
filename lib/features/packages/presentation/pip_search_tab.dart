import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/package_info.dart';
import '../../../widgets/confirm_dialog.dart';
import '../application/package_controller.dart';
import '../data/pip_index.dart';
import '../data/pip_search.dart';
import '../data/pip_sources.dart';
import '../data/pip_versions.dart';

/// “搜索”页：按名称查详情后安装；下载过名称索引后支持模糊匹配。
class PipSearchTab extends ConsumerStatefulWidget {
  const PipSearchTab({super.key, required this.onInstalling});

  /// 开始安装时切到能看日志的页。
  final VoidCallback onInstalling;

  @override
  ConsumerState<PipSearchTab> createState() => _PipSearchTabState();
}

class _PipSearchTabState extends ConsumerState<PipSearchTab>
    with AutomaticKeepAliveClientMixin {
  final _query = TextEditingController();
  PypiProject? _project;
  String? _version;
  List<String> _matches = const [];
  String _status = '';
  bool _searching = false;
  bool _downloading = false;
  bool _hasIndex = false;

  /// 只接受最后一次查询的结果。
  int _generation = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _checkIndex();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<String> _indexPath() async {
    final dir = await getApplicationSupportDirectory();
    return '${dir.path}/pip_index_names.txt';
  }

  Future<void> _checkIndex() async {
    try {
      final exists = await File(await _indexPath()).exists();
      if (mounted) setState(() => _hasIndex = exists);
    } catch (_) {
      // 拿不到目录时只用准确名称查询。
    }
  }

  Future<String> _source() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(pipIndexPrefKey)?.trim() ?? '';
    return saved.isEmpty ? officialIndexUrl : saved;
  }

  Future<void> _downloadIndex() async {
    setState(() {
      _downloading = true;
      _status = '正在下载名称索引…';
    });
    var status = '';
    try {
      var source = await _source();
      // CPU 源只有很少几个包。
      if (source == torchCpuIndexUrl) source = officialIndexUrl;
      final count = await downloadNameIndex(source, await _indexPath());
      status = '索引已下载，共 $count 个包名';
    } catch (e) {
      status = '索引下载失败：${e is HttpException ? e.message : e.runtimeType}';
    }
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _status = status;
    });
    await _checkIndex();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    FocusScope.of(context).unfocus();
    final generation = ++_generation;
    setState(() {
      _matches = const [];
      _project = null;
    });
    if (_hasIndex) {
      try {
        final matches = await searchNameFile(await _indexPath(), query);
        if (!mounted || generation != _generation) return;
        setState(() => _matches = matches);
      } catch (_) {
        // 索引读不了时仍按准确名称查。
      }
    }
    await _open(query, generation);
  }

  Future<void> _open(String name, [int? current]) async {
    final generation = current ?? ++_generation;
    setState(() {
      _searching = true;
      _project = null;
      _version = null;
      _status = '查询 $name…';
    });
    PypiProject? project;
    var status = '';
    try {
      project = await fetchProject(await _source(), name);
      if (project == null) status = '当前源里没有名为 $name 的包';
    } catch (e) {
      status = '查询失败：${e is HttpException ? e.message : e.runtimeType}';
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _searching = false;
      _project = project;
      _status = status;
    });
  }

  Future<void> _install(PypiProject project, PackageInfo? installed) async {
    if (ref.read(packageControllerProvider).isInstalling) return;
    final controller = ref.read(packageControllerProvider.notifier);
    final version = _version;
    var index = await _source();
    if (!mounted) return;
    if (ref.read(packageControllerProvider).supportsRequirementsInstall &&
        isTorchFamily(project.name) &&
        index != torchCpuIndexUrl) {
      final useCpu = await ConfirmDialog.show(
        context,
        title: '用 CPU 版源装 ${project.name}？',
        content: '其他源给的是带 CUDA 的版本，手机用不上。只这一次换源。',
        confirmText: '用 CPU 源',
        cancelText: '用当前源',
      );
      if (useCpu) index = torchCpuIndexUrl;
      if (!mounted) return;
    }
    widget.onInstalling();
    // 应用目录里已有时要走覆盖安装，普通安装不会替换旧文件。
    if (installed != null && installed.isUserPackage) {
      await controller.repair(
        project.name,
        version: version ?? project.latest,
        indexUrl: index,
      );
    } else {
      await controller.install(
        project.name,
        version: version,
        indexUrl: index,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final busy = ref.watch(
      packageControllerProvider.select((s) => s.isInstalling),
    );
    final packages = ref.watch(
      packageControllerProvider.select((s) => s.packages),
    );
    final installed = {
      for (final pkg in packages) normalizePipName(pkg.name): pkg,
    };
    final project = _project;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _query,
                autocorrect: false,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(hintText: '包名'),
                onSubmitted: (_) => _search(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _search, child: const Text('搜索')),
          ],
        ),
        TextButton(
          onPressed: _downloading ? null : _downloadIndex,
          child: Text(
            _hasIndex ? '更新名称索引（约 8 MB）' : '下载名称索引用于模糊匹配（约 8 MB）',
          ),
        ),
        if (_downloading || _searching) const LinearProgressIndicator(),
        if (_status.isNotEmpty) Text(_status),
        if (project != null)
          _card(project, installed[normalizePipName(project.name)], busy),
        if (_matches.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('名称匹配'),
          ),
          for (final name in _matches)
            ListTile(
              dense: true,
              title: Text(name),
              trailing: installed.containsKey(name) ? const Text('已装') : null,
              onTap: () => _open(name),
            ),
        ],
      ],
    );
  }

  Widget _card(PypiProject project, PackageInfo? installed, bool busy) {
    final outdated = installed != null &&
        !isFromOtherIndex(installed.version) &&
        isNewerVersion(project.latest, installed.version);
    // 内置引擎不能覆盖安装已有的包。
    final locked = installed != null &&
        installed.isUserPackage &&
        !ref.read(packageControllerProvider).supportsRequirementsInstall;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${project.name} ${project.latest}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (project.summary.isNotEmpty) Text(project.summary),
            if (project.requiresPython.isNotEmpty)
              Text('要求 Python ${project.requiresPython}'),
            if (installed != null)
              Text(
                '已装 ${installed.version} · ${installed.location}'
                '${outdated ? ' · 可更新' : ''}',
              ),
            DropdownButton<String?>(
              value: _version,
              isExpanded: true,
              items: [
                const DropdownMenuItem<String?>(child: Text('最新版')),
                for (final version in project.versions.take(200))
                  DropdownMenuItem<String?>(
                    value: version,
                    child: Text(version),
                  ),
              ],
              onChanged: (value) => setState(() => _version = value),
            ),
            FilledButton(
              onPressed: busy || locked
                  ? null
                  : () => _install(project, installed),
              child: Text(
                locked
                    ? '已安装，换版本请先卸载'
                    : installed != null && installed.isUserPackage
                        ? '换成所选版本'
                        : '安装',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
