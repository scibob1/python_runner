import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../pages/app_file_picker_page.dart';
import '../../../services/native_bridge.dart';
import '../application/package_controller.dart';

/// “安装”页：按名称和版本安装、选择 requirements.txt、查看完整日志。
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

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _name.dispose();
    _version.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<String?> _indexUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('pypi_index_url');
  }

  Future<void> _install() async {
    final name = _name.text.trim();
    if (name.isEmpty || ref.read(packageControllerProvider).isInstalling) {
      return;
    }
    final version = _version.text.trim();
    final controller = ref.read(packageControllerProvider.notifier);
    FocusScope.of(context).unfocus();
    await controller.install(
      name,
      version: version.isEmpty ? null : version,
      indexUrl: await _indexUrl(),
    );
  }

  Future<void> _installRequirements() async {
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
    final content = utf8.decode(bytes ?? const [], allowMalformed: true);
    if (content.trim().isEmpty) {
      _snack('requirements.txt 是空的');
      return;
    }
    final controller = ref.read(packageControllerProvider.notifier);
    await controller.installRequirementsFromContent(
      content: content,
      displayName: fileName,
      indexUrl: await _indexUrl(),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final busy = ref.watch(
      packageControllerProvider.select((s) => s.isInstalling),
    );
    final log = widget.log;

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _name,
                  autocorrect: false,
                  decoration: const InputDecoration(hintText: '包名'),
                  onSubmitted: (_) => _install(),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _version,
                  autocorrect: false,
                  decoration: const InputDecoration(hintText: '版本（可选）'),
                  onSubmitted: (_) => _install(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: busy ? null : _install,
                child: const Text('安装'),
              ),
              OutlinedButton(
                onPressed: busy ? null : _installRequirements,
                child: const Text('requirements.txt'),
              ),
              TextButton(
                onPressed: log.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(
                          ClipboardData(text: log.join('\n')),
                        );
                        _snack('日志已复制');
                      },
                child: const Text('复制日志'),
              ),
              TextButton(
                onPressed: log.isEmpty || busy ? null : widget.onClearLog,
                child: const Text('清空'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              reverse: true,
              itemCount: log.length,
              itemBuilder: (context, index) => Text(
                log[log.length - 1 - index],
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
