import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/package_info.dart';
import '../../../widgets/confirm_dialog.dart';
import '../application/package_controller.dart';
import '../data/pip_catalog.dart';
import '../data/pip_schemes.dart';
import '../data/pip_search.dart';
import '../data/pip_sources.dart';

/// “组合”页：预制和自定义方案，以及按分类浏览的库清单。
class PipSchemesTab extends ConsumerStatefulWidget {
  const PipSchemesTab({super.key, required this.onInstalling});

  /// 开始安装时切到能看日志的页。
  final VoidCallback onInstalling;

  @override
  ConsumerState<PipSchemesTab> createState() => _PipSchemesTabState();
}

class _PipSchemesTabState extends ConsumerState<PipSchemesTab>
    with AutomaticKeepAliveClientMixin {
  static const _all = '全部';
  static const _installedOnly = '已安装';
  static const _pageSize = 50;

  bool _catalog = false;
  String _category = _all;
  String _query = '';
  int _shown = _pageSize;
  List<PipScheme> _custom = [];

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(
      () => _custom = decodeSchemes(prefs.getString(pipSchemesPrefKey)),
    );
  }

  Future<void> _save(List<PipScheme> schemes) async {
    setState(() => _custom = schemes);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(pipSchemesPrefKey, encodeSchemes(schemes));
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Map<String, PackageInfo> _installed() => {
        for (final pkg in ref.read(packageControllerProvider).packages)
          normalizePipName(pkg.name): pkg,
      };

  /// 只装还没装的；torch 系列走 CPU 源，其余走当前源。
  Future<void> _install(List<String> packages) async {
    if (ref.read(packageControllerProvider).isInstalling) return;
    final installed = _installed();
    final missing = [
      for (final spec in packages)
        if (!installed.containsKey(
          normalizePipName(spec.split(RegExp(r'[=<>!~\[;]')).first),
        ))
          spec,
    ];
    if (missing.isEmpty) {
      _snack('都已经装了');
      return;
    }
    final controller = ref.read(packageControllerProvider.notifier);
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(pipIndexPrefKey)?.trim() ?? '';
    final source = saved.isEmpty ? officialIndexUrl : saved;
    if (!mounted) return;
    widget.onInstalling();
    final others = missing.where((s) => !isTorchFamily(s)).toList();
    if (others.isNotEmpty) {
      await controller.installRequirementsFromContent(
        content: others.join('\n'),
        indexUrl: source == torchCpuIndexUrl ? officialIndexUrl : source,
      );
      if (!mounted) return;
      // 前一步失败就停下，免得下一次安装把它的日志盖掉。
      final log = ref.read(packageControllerProvider).installLog;
      if (log.isNotEmpty && log.last.contains('失败')) return;
    }
    for (final spec in missing.where(isTorchFamily)) {
      await controller.install(spec, indexUrl: torchCpuIndexUrl);
    }
  }

  Future<void> _uninstall(String title, List<String> packages) async {
    final installed = _installed();
    final targets = [
      for (final name in packages)
        if (installed[normalizePipName(name)] case final pkg?
            when pkg.isUserPackage)
          pkg.name,
    ];
    if (targets.isEmpty) {
      _snack('应用目录里没有装这些包');
      return;
    }
    final confirmed = await ConfirmDialog.show(
      context,
      title: '卸载 $title',
      content: '将卸载：${targets.join('、')}\n其他包依赖它们时会受影响。',
      confirmText: '卸载',
      confirmColor: Theme.of(context).colorScheme.error,
    );
    if (!confirmed || !mounted) return;
    final controller = ref.read(packageControllerProvider.notifier);
    var failed = 0;
    for (final name in targets) {
      // 前面的卸载可能已经把它当作无用依赖清掉了。
      if (!_installed().containsKey(normalizePipName(name))) continue;
      final result = await controller.uninstall(name);
      if (!result.success) failed++;
    }
    _snack(failed == 0 ? '卸载完成' : '$failed 个卸载失败');
  }

  Future<void> _edit([int? index]) async {
    final old = index == null ? null : _custom[index];
    final name = TextEditingController(text: old?.name ?? '');
    final packages = TextEditingController(
      text: old?.packages.join('\n') ?? '',
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(old == null ? '新建方案' : '编辑方案'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(hintText: '方案名称'),
              ),
              TextField(
                controller: packages,
                autocorrect: false,
                minLines: 4,
                maxLines: 8,
                decoration: const InputDecoration(hintText: '包名，每行一个'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    final title = name.text.trim();
    final list = batchToRequirements(packages.text)
        .split('\n')
        .where((line) => line.isNotEmpty)
        .toList();
    if (saved != true || !mounted) return;
    if (title.isEmpty || list.isEmpty) {
      _snack('名称和包名都要填');
      return;
    }
    final next = [..._custom];
    final scheme = PipScheme(title, list);
    if (index == null) {
      next.add(scheme);
    } else {
      next[index] = scheme;
    }
    await _save(next);
  }

  Future<void> _delete(int index) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: '删除方案 ${_custom[index].name}',
      content: '只删除方案，不卸载包。',
      confirmText: '删除',
      confirmColor: Theme.of(context).colorScheme.error,
    );
    if (!confirmed || !mounted) return;
    await _save([..._custom]..removeAt(index));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final busy = ref.watch(
      packageControllerProvider.select((s) => s.isInstalling),
    );
    ref.watch(packageControllerProvider.select((s) => s.packages));
    final installed = _installed();

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('方案')),
            ButtonSegment(value: true, label: Text('库清单')),
          ],
          selected: {_catalog},
          onSelectionChanged: (value) =>
              setState(() => _catalog = value.first),
        ),
        const SizedBox(height: 8),
        if (_catalog)
          ..._catalogRows(installed, busy)
        else
          ..._schemeRows(installed, busy),
      ],
    );
  }

  List<Widget> _schemeRows(Map<String, PackageInfo> installed, bool busy) => [
        for (final scheme in presetSchemes) _card(scheme, installed, busy),
        Row(
          children: [
            const Expanded(child: Text('我的方案')),
            TextButton(onPressed: _edit, child: const Text('新建')),
          ],
        ),
        for (var i = 0; i < _custom.length; i++)
          _card(_custom[i], installed, busy, index: i),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('想做某件事该装什么'),
          children: [
            for (final (task, advice) in pipGuides)
              ListTile(dense: true, title: Text(task), subtitle: Text(advice)),
          ],
        ),
      ];

  Widget _card(
    PipScheme scheme,
    Map<String, PackageInfo> installed,
    bool busy, {
    int? index,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              scheme.name,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            Text(
              [
                for (final name in scheme.packages)
                  installed.containsKey(normalizePipName(name))
                      ? '$name ✓'
                      : name,
              ].join('、'),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: busy ? null : () => _install(scheme.packages),
                  child: const Text('一键安装'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => _uninstall(scheme.name, scheme.packages),
                  child: const Text('卸载'),
                ),
                if (index != null) ...[
                  TextButton(
                    onPressed: () => _edit(index),
                    child: const Text('编辑'),
                  ),
                  TextButton(
                    onPressed: () => _delete(index),
                    child: const Text('删除'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _catalogRows(Map<String, PackageInfo> installed, bool busy) {
    final entries = catalogEntries.where((entry) {
      if (_category == _installedOnly) {
        if (!installed.containsKey(normalizePipName(entry.name))) return false;
      } else if (_category != _all && entry.category != _category) {
        return false;
      }
      return _query.isEmpty ||
          entry.name.toLowerCase().contains(_query) ||
          entry.description.toLowerCase().contains(_query);
    }).toList();

    return [
      Row(
        children: [
          Expanded(
            child: TextField(
              autocorrect: false,
              decoration: const InputDecoration(hintText: '搜索名称或说明'),
              onChanged: (value) => setState(() {
                _query = value.trim().toLowerCase();
                _shown = _pageSize;
              }),
            ),
          ),
          const SizedBox(width: 8),
          DropdownButton<String>(
            value: _category,
            items: [
              for (final name in [_all, _installedOnly, ...pipCatalog.keys])
                DropdownMenuItem(value: name, child: Text(name)),
            ],
            onChanged: (value) => setState(() {
              _category = value ?? _all;
              _shown = _pageSize;
            }),
          ),
        ],
      ),
      Text('${entries.length} 个'),
      for (final entry in entries.take(_shown))
        ListTile(
          dense: true,
          title: Text(entry.name),
          subtitle: Text(
            entry.sourceOnly
                ? '${entry.description} · 需从源码安装，可能失败'
                : entry.description,
          ),
          trailing: installed.containsKey(normalizePipName(entry.name))
              ? (installed[normalizePipName(entry.name)]!.isUserPackage
                  ? TextButton(
                      onPressed: busy
                          ? null
                          : () => _uninstall(entry.name, [entry.name]),
                      child: const Text('卸载'),
                    )
                  : const Text('已装'))
              : TextButton(
                  onPressed: busy ? null : () => _install([entry.name]),
                  child: const Text('安装'),
                ),
        ),
      if (entries.length > _shown)
        TextButton(
          onPressed: () => setState(() => _shown += _pageSize),
          child: Text('显示更多（还有 ${entries.length - _shown} 个）'),
        ),
    ];
  }
}
