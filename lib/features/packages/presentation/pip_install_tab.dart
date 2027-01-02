import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../pages/app_file_picker_page.dart';
import '../../../services/native_bridge.dart';
import '../../../widgets/confirm_dialog.dart';
import '../application/package_controller.dart';
import '../data/pip_diagnostics.dart';
import '../data/pip_sources.dart';
import '../data/pip_versions.dart';

/// “安装”页：装包源、单个和批量安装、常用库、安装日志。
class PipInstallTab extends ConsumerStatefulWidget {
  const PipInstallTab({
    super.key,
    required this.log,
    required this.onClearLog,
  });

  final List<String> log;
  final VoidCallback onClearLog;

  @override
  ConsumerState<PipInstallTab> createState() => _PipInstallTabState();
}

class _PipInstallTabState extends ConsumerState<PipInstallTab>
    with AutomaticKeepAliveClientMixin {
  final _name = TextEditingController();
  final _version = TextEditingController();
  final _batch = TextEditingController();
  String _source = officialIndexUrl;

  /// 用户自己的源；切到别的源后仍保留在下拉框里。
  String? _custom;
  static const _customKey = 'pip_custom_source';
  bool _testing = false;

  /// 上一次安装，换源重试时用。
  Future<void> Function(String indexUrl)? _last;
  String _lastIndex = officialIndexUrl;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadSource();
  }

  @override
  void dispose() {
    _name.dispose();
    _version.dispose();
    _batch.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  /// 设置页也能改源，所以每次用之前现读。
  Future<String> _loadSource() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(pipIndexPrefKey)?.trim() ?? '';
    final source = saved.isEmpty ? officialIndexUrl : saved;
    var custom = prefs.getString(_customKey);
    if (!pipSources.any((s) => s.url == source) && source != custom) {
      custom = source;
      await prefs.setString(_customKey, source);
    }
    if (mounted && (source != _source || custom != _custom)) {
      setState(() {
        _source = source;
        _custom = custom;
      });
    }
    return source;
  }

  Future<void> _editCustom() async {
    final text = TextEditingController(text: _custom ?? '');
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('自定义源'),
        content: TextField(
          controller: text,
          autocorrect: false,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'https://…/simple'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, text.text.trim()),
            child: const Text('使用'),
          ),
        ],
      ),
    );
    if (url == null || !mounted) return;
    if (!url.startsWith('https://')) {
      _snack('源地址要以 https:// 开头');
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_customKey, url);
    if (!mounted) return;
    setState(() => _custom = url);
    await _saveSource(url);
  }

  Future<void> _saveSource(String url) async {
    setState(() => _source = url);
    final prefs = await SharedPreferences.getInstance();
    if (url == officialIndexUrl) {
      await prefs.remove(pipIndexPrefKey);
    } else {
      await prefs.setString(pipIndexPrefKey, url);
    }
  }

  Future<void> _run(
    String indexUrl,
    Future<void> Function(String indexUrl) action,
  ) async {
    setState(() {
      _last = action;
      _lastIndex = indexUrl;
    });
    await action(indexUrl);
  }

  Future<void> _installSpec(String name, String version) async {
    if (name.isEmpty || ref.read(packageControllerProvider).isInstalling) {
      return;
    }
    FocusScope.of(context).unfocus();
    var index = await _loadSource();
    if (!mounted) return;
    if (ref.read(packageControllerProvider).supportsRequirementsInstall &&
        isTorchFamily(name) &&
        index != torchCpuIndexUrl) {
      final useCpu = await ConfirmDialog.show(
        context,
        title: '用 CPU 版源装 $name？',
        content: '其他源给的是带 CUDA 的版本，手机用不上。只这一次换源。',
        confirmText: '用 CPU 源',
        cancelText: '用当前源',
      );
      if (useCpu) index = torchCpuIndexUrl;
      if (!mounted) return;
    }
    final controller = ref.read(packageControllerProvider.notifier);
    await _run(
      index,
      (url) => controller.install(
        name,
        version: version.isEmpty ? null : version,
        indexUrl: url,
      ),
    );
  }

  Future<void> _installContent(String content) async {
    if (content.trim().isEmpty) {
      _snack('没有可安装的内容');
      return;
    }
    FocusScope.of(context).unfocus();
    final controller = ref.read(packageControllerProvider.notifier);
    await _run(
      await _loadSource(),
      (url) => controller.installRequirementsFromContent(
        content: content,
        indexUrl: url,
      ),
    );
  }

  Future<void> _installFile() async {
    final selected = await AppFilePickerPage.pickFile(
      context,
      title: '选择 requirements.txt',
      exactFileName: 'requirements.txt',
    );
    if (selected == null) return;

    String fileName;
    List<int>? bytes;
    if (selected.useSystemPicker) {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['txt'],
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return;
      fileName = picked.files.first.name;
      bytes = picked.files.first.bytes;
    } else {
      fileName = selected.name;
      bytes = await NativeBridge().readFilePickerFile(selected.path);
    }
    if (!mounted) return;
    if (fileName.toLowerCase() != 'requirements.txt') {
      _snack('请选择名为 requirements.txt 的文件');
      return;
    }
    await _installContent(
      utf8.decode(bytes ?? const [], allowMalformed: true),
    );
  }

  Future<void> _upgradePip() async {
    final controller = ref.read(packageControllerProvider.notifier);
    var index = await _loadSource();
    // CPU 源里没有 pip。
    if (index == torchCpuIndexUrl) index = officialIndexUrl;
    await _run(index, (url) => controller.repair('pip', indexUrl: url));
  }

  Future<void> _testSources() async {
    setState(() => _testing = true);
    await _loadSource();
    final custom = _custom;
    final sources = [
      ...pipSources,
      if (custom != null && !pipSources.any((s) => s.url == custom))
        PipSource('自定义', custom),
    ];
    final results = await Future.wait(
      sources.map((source) async {
        try {
          return (source, await probeSource(source.url), '');
        } catch (e) {
          final reason = e is HttpException
              ? e.message
              : e is TimeoutException
                  ? '超时'
                  : '连接失败';
          return (source, -1, reason);
        }
      }),
    );
    if (!mounted) return;
    setState(() => _testing = false);
    results.sort((a, b) {
      if ((a.$2 < 0) != (b.$2 < 0)) return a.$2 < 0 ? 1 : -1;
      return a.$2.compareTo(b.$2);
    });
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('下载测试（点可用的源切换）'),
        children: [
          for (final (source, ms, reason) in results)
            SimpleDialogOption(
              onPressed: ms < 0
                  ? null
                  : () => Navigator.pop(dialogContext, source.url),
              child: Text(
                ms < 0
                    ? '${source.name}：不可用（$reason）'
                    : '${source.name}：$ms ms',
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    if (!ref.read(packageControllerProvider).isInstalling) {
      await _saveSource(chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final busy = ref.watch(
      packageControllerProvider.select((s) => s.isInstalling),
    );
    final pipVersion = ref.watch(
      packageControllerProvider.select((s) {
        for (final pkg in s.packages) {
          if (pkg.name.toLowerCase() == 'pip') return pkg.version;
        }
        return '';
      }),
    );
    final log = widget.log;
    final colors = Theme.of(context).colorScheme;
    final failed = !busy &&
        log.isNotEmpty &&
        (log.last.contains('失败') || log.last.startsWith('Error:'));
    final failure = failed ? classifyPipFailure(log) : null;
    final retry = _last;
    final debian = ref.watch(
      packageControllerProvider.select((s) => s.supportsRequirementsInstall),
    );
    bool known(String url) => pipSources.any((s) => s.url == url);
    final custom = known(_source) ? _custom : _source;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (debian && isNewerVersion('23.2', pipVersion))
          Card(
            child: ListTile(
              title: Text('pip $pipVersion 过旧'),
              subtitle: const Text('部分源会装不上，建议升级。'),
              trailing: TextButton(
                onPressed: busy ? null : _upgradePip,
                child: const Text('升级'),
              ),
            ),
          ),
        Row(
          children: [
            const Text('源 '),
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                value: _source,
                items: [
                  for (final source in pipSources)
                    DropdownMenuItem(
                      value: source.url,
                      child: Text(source.name),
                    ),
                  if (custom != null && !known(custom))
                    DropdownMenuItem(
                      value: custom,
                      child: Text(
                        '自定义：${Uri.tryParse(custom)?.host ?? custom}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onTap: _loadSource,
                onChanged: busy
                    ? null
                    : (url) {
                        if (url != null) _saveSource(url);
                      },
              ),
            ),
            TextButton(
              onPressed: _testing ? null : _testSources,
              child: Text(_testing ? '测速中' : '测速'),
            ),
            IconButton(
              tooltip: '自定义源',
              icon: const Icon(Icons.edit_outlined, size: 20),
              onPressed: busy ? null : _editCustom,
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _name,
                autocorrect: false,
                decoration: const InputDecoration(hintText: '包名'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _version,
                autocorrect: false,
                decoration: const InputDecoration(hintText: '版本（可选）'),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: busy
                  ? null
                  : () => _installSpec(
                        _name.text.trim(),
                        _version.text.trim(),
                      ),
              child: const Text('安装'),
            ),
          ],
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('批量安装'),
          children: [
            TextField(
              controller: _batch,
              autocorrect: false,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(
                hintText: '每行一个，可带版本号，可直接粘贴复制的清单',
                border: OutlineInputBorder(),
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: busy
                      ? null
                      : () => _installContent(batchToRequirements(_batch.text)),
                  child: const Text('全部安装'),
                ),
                OutlinedButton(
                  onPressed: busy ? null : _installFile,
                  child: const Text('选 requirements.txt'),
                ),
              ],
            ),
          ],
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('常用库'),
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final (name, hint) in quickPackages)
                  Tooltip(
                    message: hint,
                    child: ActionChip(
                      label: Text('$name · $hint'),
                      onPressed: busy ? null : () => _installSpec(name, ''),
                    ),
                  ),
              ],
            ),
          ],
        ),
        if (failure != null)
          Card(
            color: colors.errorContainer,
            child: ListTile(
              title: Text(failure.title),
              subtitle: Text(failure.advice),
              trailing: retry == null
                  ? null
                  : failure.tryOfficial &&
                          _lastIndex != officialIndexUrl &&
                          _lastIndex != torchCpuIndexUrl
                      ? TextButton(
                          onPressed: () => _run(officialIndexUrl, retry),
                          child: const Text('用官方源重试'),
                        )
                      // 下载完的文件在 pip 缓存里，重试不用从头下。
                      : TextButton(
                          onPressed: () => _run(_lastIndex, retry),
                          child: const Text('重试'),
                        ),
            ),
          ),
        Row(
          children: [
            const Expanded(child: Text('安装日志')),
            TextButton(
              onPressed: log.isEmpty
                  ? null
                  : () {
                      Clipboard.setData(
                        ClipboardData(text: redactPipLog(log.join('\n'))),
                      );
                      _snack('日志已复制');
                    },
              child: const Text('复制'),
            ),
            TextButton(
              onPressed: log.isEmpty || busy ? null : widget.onClearLog,
              child: const Text('清空'),
            ),
          ],
        ),
        SizedBox(
          height: 280,
          child: ListView.builder(
            reverse: true,
            itemCount: log.length,
            itemBuilder: (context, index) => Text(
              redactPipLog(log[log.length - 1 - index]),
              style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
            ),
          ),
        ),
      ],
    );
  }
}
